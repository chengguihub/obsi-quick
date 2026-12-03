import datetime
import hashlib
import hmac
import json
import mimetypes
import os
import re
import threading
import time
import urllib.error
import urllib.request
from contextlib import asynccontextmanager
from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import unquote

import boto3
import yaml
from botocore.config import Config
from botocore.exceptions import ClientError
from fastapi import FastAPI, HTTPException, Query, Request, Response
from fastapi.responses import FileResponse, JSONResponse, StreamingResponse
from pydantic import BaseModel

S3_ENDPOINT = os.environ.get("S3_ENDPOINT", "http://127.0.0.1:3900")
S3_REGION = os.environ.get("S3_REGION", "us-east-1")
S3_BUCKET = os.environ.get("S3_BUCKET", "obsidian-sync")
S3_ACCESS_KEY = os.environ.get("S3_ACCESS_KEY", "")
S3_SECRET_KEY = os.environ.get("S3_SECRET_KEY", "")
REFRESH_INTERVAL_SEC = int(os.environ.get("REFRESH_INTERVAL_SEC", "120"))
APP_API_TOKEN = os.environ.get("APP_API_TOKEN", "").strip()
REQUIRE_API_TOKEN = os.environ.get("REQUIRE_API_TOKEN", "false").lower() == "true"
ALLOW_PROXY_COOKIE = os.environ.get("ALLOW_PROXY_COOKIE", "true").lower() == "true"
UPDATE_GITHUB_REPO = os.environ.get("UPDATE_GITHUB_REPO", "chengguihub/obsi-quick").strip() or "chengguihub/obsi-quick"
INBOX_FOLDER = os.environ.get("INBOX_FOLDER", "Inbox").strip().strip("/") or "Inbox"
FEATURED_FOLDERS = {
    item.strip()
    for item in os.environ.get("FEATURED_FOLDERS", "").split(",")
    if item.strip()
}
EXCLUDED_PREFIXES = tuple(
    item.strip()
    for item in os.environ.get("EXCLUDED_PREFIXES", ".obsidian/,.obsidian-mcp/").split(",")
    if item.strip()
)

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
STATIC_DIR = os.path.join(BASE_DIR, "static")

s3 = boto3.client(
    "s3",
    endpoint_url=S3_ENDPOINT,
    aws_access_key_id=S3_ACCESS_KEY,
    aws_secret_access_key=S3_SECRET_KEY,
    region_name=S3_REGION,
    config=Config(s3={"addressing_style": "path"}),
)

_lock = threading.RLock()
_stop_event = threading.Event()
_cache: Dict[str, Any] = {
    "notes": {},        # path -> dict
    "assets": {},       # path -> {"etag": ..., "size": ...}
    "asset_by_name": {},  # lower basename -> full path
    "last_sync": None,
}


def parse_frontmatter(raw_text: str) -> Tuple[Dict[str, Any], str]:
    text = raw_text.lstrip("\ufeff")
    if text.startswith("---\n") or text.startswith("---\r\n"):
        lines = text.splitlines(keepends=True)
        end_idx = None
        for idx in range(1, len(lines)):
            if lines[idx].strip() == "---":
                end_idx = idx
                break
        if end_idx is not None:
            yaml_block = "".join(lines[1:end_idx])
            body = "".join(lines[end_idx + 1 :]).lstrip("\r\n")
            try:
                meta = yaml.safe_load(yaml_block)
                if isinstance(meta, dict):
                    return meta, body
            except Exception:
                pass
    return {}, text


def make_excerpt(body: str, max_len: int = 120) -> str:
    lines = []
    for ln in body.splitlines():
        s = ln.strip()
        if not s or s.startswith("#") or s.startswith("---") or s.startswith("![["):
            continue
        s = re.sub(r"\[\[([^\]]+)\]\]", r"\1", s)
        s = re.sub(r"[*_`>]+", "", s).strip()
        if s:
            lines.append(s)
        if sum(len(x) for x in lines) >= max_len:
            break
    joined = " ".join(lines)
    return (joined[:max_len] + "…") if len(joined) > max_len else joined


def folder_of(path: str) -> str:
    if "/" not in path:
        return "根目录"
    return path.split("/", 1)[0]


def format_dt(dt_val: Any) -> str:
    if isinstance(dt_val, datetime.datetime):
        local_dt = dt_val.astimezone(datetime.timezone(datetime.timedelta(hours=8)))
        return local_dt.strftime("%Y-%m-%d %H:%M")
    return str(dt_val or "")


def build_note_record(path: str, raw_text: str, etag: str, last_modified: Any) -> Dict[str, Any]:
    meta, body = parse_frontmatter(raw_text)
    fname = os.path.basename(path)
    title = os.path.splitext(fname)[0]
    fld = folder_of(path)
    status = str(meta.get("状态") or "").strip()
    if not status:
        status = "索引" if fld == "根目录" else "笔记"
    permanent_val = meta.get("常驻")
    if isinstance(permanent_val, bool):
        permanent = "是" if permanent_val else "否"
    else:
        permanent = str(permanent_val or "否").strip() or "否"
    source = str(meta.get("来源") or "").strip()

    ts = 0.0
    if isinstance(last_modified, datetime.datetime):
        ts = last_modified.timestamp()

    return {
        "id": path,
        "path": path,
        "title": title,
        "folder": fld,
        "status": status,
        "permanent": permanent,
        "source": source,
        "updated": format_dt(last_modified),
        "updated_short": format_dt(last_modified)[5:10] if last_modified else "",
        "ts": ts,
        "etag": etag.strip('"'),
        "excerpt": make_excerpt(body),
        "body": body,
        "raw": raw_text,
        "meta": {k: str(v) for k, v in meta.items() if v is not None},
    }


def sync_from_s3(full: bool = False) -> Dict[str, int]:
    paginator = s3.get_paginator("list_objects_v2")
    remote_mds: Dict[str, Dict[str, Any]] = {}
    remote_assets: Dict[str, Dict[str, Any]] = {}

    for page in paginator.paginate(Bucket=S3_BUCKET):
        for obj in page.get("Contents", []):
            key = obj["Key"]
            if key.endswith("/") or any(key.startswith(p) for p in EXCLUDED_PREFIXES):
                continue
            etag = str(obj.get("ETag", "")).strip('"')
            lm = obj.get("LastModified")
            lower = key.lower()
            if lower.endswith(".md"):
                remote_mds[key] = {"etag": etag, "lm": lm}
            elif not lower.endswith(".base") and not lower.endswith(".canvas"):
                remote_assets[key] = {"etag": etag, "size": obj.get("Size", 0)}

    with _lock:
        existing_notes = {} if full else dict(_cache["notes"])

    new_notes: Dict[str, Dict[str, Any]] = {}
    fetched = 0
    for key, info in remote_mds.items():
        prev = existing_notes.get(key)
        if prev and prev["etag"] == info["etag"]:
            new_notes[key] = prev
            continue
        resp = s3.get_object(Bucket=S3_BUCKET, Key=key)
        raw_text = resp["Body"].read().decode("utf-8", errors="replace")
        new_notes[key] = build_note_record(key, raw_text, info["etag"], info["lm"])
        fetched += 1

    asset_by_name: Dict[str, str] = {}
    for key in sorted(remote_assets.keys()):
        base = os.path.basename(key).lower()
        if base not in asset_by_name:
            asset_by_name[base] = key

    now_str = datetime.datetime.now(
        datetime.timezone(datetime.timedelta(hours=8))
    ).strftime("%Y-%m-%d %H:%M:%S")

    with _lock:
        _cache["notes"] = new_notes
        _cache["assets"] = remote_assets
        _cache["asset_by_name"] = asset_by_name
        _cache["last_sync"] = now_str

    # 被删掉的笔记不再留在双链缓存里，否则常驻内存只增不减。
    with _graph_cache_lock:
        for stale_id in [k for k in _link_cache if k not in new_notes]:
            _link_cache.pop(stale_id, None)

    return {"total_md": len(new_notes), "fetched": fetched, "assets": len(remote_assets)}


def _bg_refresh_loop():
    while not _stop_event.wait(REFRESH_INTERVAL_SEC):
        try:
            sync_from_s3(full=False)
        except Exception as exc:
            print(f"[sync_loop_warn] {exc}")


@asynccontextmanager
async def lifespan(_app: FastAPI):
    try:
        info = sync_from_s3(full=True)
        print(f"[startup_sync] {info}")
    except Exception as exc:
        print(f"[startup_sync_error] {exc}")
    t = threading.Thread(target=_bg_refresh_loop, daemon=True)
    t.start()
    yield
    _stop_event.set()


app = FastAPI(title="Obsidian Mobile Flashcards", lifespan=lifespan)

WIKILINK_RE = re.compile(r"(?<!!)\[\[([^\]]+)\]\]")


def extract_wikilinks(body: str) -> List[str]:
    seen = set()
    links: List[str] = []
    for raw_inner in WIKILINK_RE.findall(body or ""):
        target = raw_inner.split("|", 1)[0].split("#", 1)[0].strip()
        if "/" in target:
            target = target.rsplit("/", 1)[-1].strip()
        if target and target not in seen:
            seen.add(target)
            links.append(target)
    return links


@app.middleware("http")
async def verify_api_token(request: Request, call_next):
    if request.url.path.startswith("/api/") and APP_API_TOKEN:
        auth_header = request.headers.get("authorization", "").strip()
        x_token = request.headers.get("x-app-token", "").strip()
        candidate = ""
        if auth_header.lower().startswith("bearer "):
            candidate = auth_header[7:].strip()
        elif x_token:
            candidate = x_token
        elif auth_header:
            return JSONResponse(status_code=401, content={"detail": "Invalid Authorization header"})

        if candidate:
            if not hmac.compare_digest(candidate, APP_API_TOKEN):
                return JSONResponse(status_code=401, content={"detail": "Invalid API token"})
        elif REQUIRE_API_TOKEN:
            has_proxy_cookie = ALLOW_PROXY_COOKIE and bool(request.cookies.get("authelia_session"))
            if not has_proxy_cookie:
                return JSONResponse(status_code=401, content={"detail": "API token required"})
    return await call_next(request)


class NoteUpdateReq(BaseModel):
    path: str
    content: str
    expected_etag: Optional[str] = None


class InboxCreateReq(BaseModel):
    title: Optional[str] = ""
    content: str
    folder: Optional[str] = None


def card_payload(n: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "id": n["id"],
        "path": n["path"],
        "title": n["title"],
        "folder": n["folder"],
        "status": n["status"],
        "permanent": n["permanent"],
        "source": n["source"],
        "updated": n["updated"],
        "updated_short": n["updated_short"],
        "etag": n["etag"],
        "excerpt": n["excerpt"],
        "body": n["body"],
        "raw": n["raw"],
        "meta": n["meta"],
    }


@app.get("/health")
def health():
    with _lock:
        return {
            "status": "ok",
            "md_count": len(_cache["notes"]),
            "asset_count": len(_cache["assets"]),
            "last_sync": _cache["last_sync"],
        }


@app.post("/api/refresh")
def refresh():
    info = sync_from_s3(full=False)
    with _lock:
        return {"ok": True, **info, "last_sync": _cache["last_sync"]}


@app.get("/api/cards")
def get_cards(scope: str = Query("featured")):
    with _lock:
        notes = list(_cache["notes"].values())
    if scope == "featured" and FEATURED_FOLDERS:
        picked = [
            n for n in notes
            if n["folder"] in FEATURED_FOLDERS
        ]
        if not picked:
            picked = list(notes)
    else:
        picked = list(notes)

    picked.sort(key=lambda x: x["ts"], reverse=True)
    return {"total": len(picked), "cards": [card_payload(n) for n in picked]}


_graph_cache_lock = threading.Lock()
# 单篇的双链结果按 etag 缓存：正文没变的笔记不再重新过一遍正则。
_link_cache: Dict[str, Dict[str, Any]] = {}
# 整张图的最终结果按「id + etag」签名缓存，笔记没变就直接返回上次算好的。
_graph_cache: Dict[str, Any] = {}


def _links_for_note(note: Dict[str, Any]) -> list:
    note_id = note["id"]
    etag = str(note.get("etag") or "")
    with _graph_cache_lock:
        cached = _link_cache.get(note_id)
        if cached is not None and cached.get("etag") == etag:
            return cached["links"]
    links = extract_wikilinks(note.get("body", ""))
    with _graph_cache_lock:
        _link_cache[note_id] = {"etag": etag, "links": links}
    return links


def _graph_signature(notes: list) -> str:
    parts = sorted(f'{n["id"]}:{n.get("etag") or ""}' for n in notes)
    return hashlib.sha1("\n".join(parts).encode("utf-8")).hexdigest()


@app.get("/api/graph")
def get_graph():
    with _lock:
        notes = list(_cache["notes"].values())

    signature = _graph_signature(notes)
    with _graph_cache_lock:
        cached = _graph_cache.get("latest")
        if cached is not None and cached.get("signature") == signature:
            return cached["payload"]

    title_to_id: Dict[str, str] = {}
    title_lower_to_id: Dict[str, str] = {}
    for n in notes:
        title_to_id.setdefault(n["title"], n["id"])
        title_lower_to_id.setdefault(n["title"].lower(), n["id"])

    nodes = []
    edges = []
    seen_edges = set()

    for n in notes:
        links = _links_for_note(n)
        nodes.append({
            "id": n["id"],
            "title": n["title"],
            "folder": n["folder"],
            "status": n["status"],
            "updated_short": n["updated_short"],
            "links": links,
        })
        src_id = n["id"]
        for link_title in links:
            tgt_id = title_to_id.get(link_title) or title_lower_to_id.get(link_title.lower())
            if tgt_id and tgt_id != src_id:
                pair = (src_id, tgt_id)
                if pair not in seen_edges:
                    seen_edges.add(pair)
                    edges.append({"source": src_id, "target": tgt_id})

    payload = {
        "total_nodes": len(nodes),
        "total_edges": len(edges),
        "nodes": nodes,
        "edges": edges,
    }
    with _graph_cache_lock:
        _graph_cache["latest"] = {"signature": signature, "payload": payload}
    return payload


@app.get("/api/search")
def search_notes(q: str = Query(""), cat: str = Query("全部")):
    q_clean = q.strip().lower()
    with _lock:
        notes = list(_cache["notes"].values())

    cat_clean = cat.strip()

    def cat_ok(n: Dict[str, Any]) -> bool:
        if not cat_clean or cat_clean == "全部":
            return True
        return n["folder"] == cat_clean

    hits = []
    for n in notes:
        if not cat_ok(n):
            continue
        title_l = n["title"].lower()
        body_l = n["body"].lower()
        if q_clean:
            title_hit = q_clean in title_l
            body_hit = q_clean in body_l
            if not (title_hit or body_hit):
                continue
            score = (
                (20 if title_l == q_clean else 0)
                + (10 if title_hit else 0)
                + (2 if n["folder"] in FEATURED_FOLDERS else 0)
                + (1 if body_hit else 0)
            )
        else:
            score = 2 if n["folder"] in FEATURED_FOLDERS else 0
        hits.append((score, n["ts"], n))

    hits.sort(key=lambda item: (item[0], item[1]), reverse=True)
    return {
        "total": len(hits),
        "items": [card_payload(item[2]) for item in hits[:80]],
    }


@app.get("/api/base")
def get_base(status: str = Query("全部"), folder: str = Query("")):
    folder_clean = folder.strip()
    with _lock:
        all_rows = [
            n for n in _cache["notes"].values()
            if not folder_clean or n["folder"] == folder_clean
        ]
    statuses = sorted({r["status"] for r in all_rows if r.get("status")})
    rows = all_rows if status == "全部" else [n for n in all_rows if n["status"] == status]
    rows.sort(key=lambda x: x["ts"], reverse=True)
    return {"total": len(rows), "statuses": statuses, "rows": [card_payload(n) for n in rows]}


@app.get("/api/note")
def get_note(path: str = Query(...)):
    clean_path = unquote(path).lstrip("/")
    with _lock:
        n = _cache["notes"].get(clean_path)
    if not n:
        raise HTTPException(status_code=404, detail="Note not found")
    return card_payload(n)


@app.put("/api/note")
def update_note(req: NoteUpdateReq):
    clean_path = req.path.lstrip("/")
    if not clean_path.endswith(".md"):
        raise HTTPException(status_code=400, detail="Only .md files can be edited")

    try:
        head = s3.head_object(Bucket=S3_BUCKET, Key=clean_path)
        remote_etag = str(head.get("ETag", "")).strip('"')
        if req.expected_etag and remote_etag != req.expected_etag.strip('"'):
            raise HTTPException(
                status_code=409,
                detail="这篇笔记刚在电脑端有更新，请先点右上角刷新后再修改，避免覆盖冲突。",
            )
    except ClientError as e:
        code = e.response.get("Error", {}).get("Code")
        if code not in ("404", "NoSuchKey"):
            raise HTTPException(status_code=500, detail=f"S3 head error: {code}")

    put_resp = s3.put_object(
        Bucket=S3_BUCKET,
        Key=clean_path,
        Body=req.content.encode("utf-8"),
        ContentType="text/markdown; charset=utf-8",
    )
    new_etag = str(put_resp.get("ETag", "")).strip('"')
    now_dt = datetime.datetime.now(datetime.timezone.utc)
    rec = build_note_record(clean_path, req.content, new_etag, now_dt)
    with _lock:
        _cache["notes"][clean_path] = rec
    return {"ok": True, "note": card_payload(rec)}


def sanitize_filename(name: str) -> str:
    cleaned = re.sub(r'[\\/:*?"<>|\r\n]+', "_", name).strip(" .")
    return cleaned[:60]


@app.post("/api/inbox")
def create_inbox_note(req: InboxCreateReq):
    body = req.content.strip()
    if not body:
        raise HTTPException(status_code=400, detail="内容不能为空")

    now_cst = datetime.datetime.now(datetime.timezone(datetime.timedelta(hours=8)))
    raw_title = (req.title or "").strip()
    if not raw_title:
        first_line = body.splitlines()[0].strip()
        raw_title = sanitize_filename(first_line[:18])
    else:
        raw_title = sanitize_filename(raw_title)

    if not raw_title:
        raw_title = f"速记_{now_cst.strftime('%Y%m%d_%H%M%S')}"

    target_folder = (req.folder or "").strip().strip("/")
    if target_folder:
        if ".." in target_folder or "\\" in target_folder:
            raise HTTPException(status_code=400, detail="非法的目录名称")
    else:
        target_folder = INBOX_FOLDER

    key = f"{target_folder}/{raw_title}.md"
    with _lock:
        if key in _cache["notes"]:
            key = f"{target_folder}/{raw_title}_{now_cst.strftime('%H%M%S')}.md"

    frontmatter = f"---\n创建时间: {now_cst.strftime('%Y-%m-%d %H:%M')}\n来源: 手机速记\n---\n\n"
    full_md = frontmatter + body + "\n"

    put_resp = s3.put_object(
        Bucket=S3_BUCKET,
        Key=key,
        Body=full_md.encode("utf-8"),
        ContentType="text/markdown; charset=utf-8",
    )
    new_etag = str(put_resp.get("ETag", "")).strip('"')
    rec = build_note_record(key, full_md, new_etag, now_cst.astimezone(datetime.timezone.utc))
    with _lock:
        _cache["notes"][key] = rec
    return {"ok": True, "note": card_payload(rec)}


@app.get("/api/asset/{name:path}")
def get_asset(name: str):
    decoded = unquote(name).lstrip("/")
    with _lock:
        assets = _cache["assets"]
        by_name = _cache["asset_by_name"]

    target_key = None
    if decoded in assets:
        target_key = decoded
    else:
        base = os.path.basename(decoded).lower()
        target_key = by_name.get(base)

    if not target_key:
        raise HTTPException(status_code=404, detail="Asset not found")

    obj = s3.get_object(Bucket=S3_BUCKET, Key=target_key)
    data = obj["Body"].read()
    mime, _ = mimetypes.guess_type(target_key)
    return Response(
        content=data,
        media_type=mime or "application/octet-stream",
        headers={"Cache-Control": "public, max-age=86400"},
    )


_update_cache_lock = threading.Lock()
_update_cache: Dict[str, Any] = {"ts": 0.0, "data": None}


def _fetch_latest_github_release() -> Dict[str, Any]:
    now = time.time()
    with _update_cache_lock:
        if _update_cache["data"] is not None and (now - _update_cache["ts"]) < 300:
            return _update_cache["data"]

    api_url = f"https://api.github.com/repos/{UPDATE_GITHUB_REPO}/releases/latest"
    req = urllib.request.Request(
        api_url,
        headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "ObsiQuick-Server/1.0",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        raise HTTPException(status_code=502, detail=f"GitHub Release 查询失败: HTTP {exc.code}")
    except Exception as exc:
        raise HTTPException(status_code=502, detail=f"GitHub Release 查询失败: {exc}")

    tag = str(payload.get("tag_name") or "").strip()
    version = tag.lstrip("vV")
    apk_asset = None
    for asset in payload.get("assets") or []:
        name = str(asset.get("name") or "")
        if name.lower().endswith(".apk"):
            apk_asset = asset
            break

    if not tag or not apk_asset:
        raise HTTPException(status_code=404, detail="未找到可用的 Android APK 发布版本")

    info = {
        "version": version,
        "tag": tag,
        "notes": str(payload.get("body") or "").strip(),
        "apk_name": str(apk_asset.get("name") or f"obsi-quick-{tag}.apk"),
        "apk_url": str(apk_asset.get("browser_download_url") or ""),
        "size": int(apk_asset.get("size") or 0),
    }
    with _update_cache_lock:
        _update_cache["ts"] = now
        _update_cache["data"] = info
    return info


@app.get("/api/app-update/latest")
def app_update_latest():
    return _fetch_latest_github_release()


@app.get("/api/app-update/download")
def app_update_download():
    info = _fetch_latest_github_release()
    apk_url = info.get("apk_url") or ""
    if not apk_url:
        raise HTTPException(status_code=404, detail="APK 下载地址为空")

    req = urllib.request.Request(
        apk_url,
        headers={"User-Agent": "ObsiQuick-Server/1.0"},
    )
    try:
        upstream = urllib.request.urlopen(req, timeout=30)
    except Exception as exc:
        raise HTTPException(status_code=502, detail=f"拉取 APK 失败: {exc}")

    def iter_chunks():
        try:
            while True:
                chunk = upstream.read(65536)
                if not chunk:
                    break
                yield chunk
        finally:
            upstream.close()

    headers = {
        "Content-Disposition": f'attachment; filename="{info["apk_name"]}"',
    }
    if info.get("size"):
        headers["Content-Length"] = str(info["size"])

    return StreamingResponse(
        iter_chunks(),
        media_type="application/vnd.android.package-archive",
        headers=headers,
    )


@app.get("/manifest.webmanifest")
def manifest():
    return JSONResponse(
        content={
            "name": "随手记 · 笔记闪卡",
            "short_name": "笔记闪卡",
            "start_url": "/",
            "display": "standalone",
            "background_color": "#F4EFE4",
            "theme_color": "#F4EFE4",
            "icons": [
                {
                    "src": "/icon.svg",
                    "sizes": "any",
                    "type": "image/svg+xml",
                    "purpose": "any maskable",
                }
            ],
        },
        media_type="application/manifest+json",
    )


@app.get("/icon.svg")
def icon_svg():
    svg = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">
  <rect width="128" height="128" rx="28" fill="#F4EFE4"/>
  <rect x="24" y="20" width="80" height="88" rx="14" fill="#FFFCF6" stroke="#D8CEBC" stroke-width="3"/>
  <path d="M40 46h48M40 64h48M40 82h30" stroke="#221F1B" stroke-width="5" stroke-linecap="round"/>
  <circle cx="88" cy="84" r="9" fill="#B23A2B"/>
</svg>"""
    return Response(content=svg, media_type="image/svg+xml")


@app.get("/static/fonts/{filename}")
def serve_font(filename: str):
    if "/" in filename or "\\" in filename or ".." in filename:
        raise HTTPException(status_code=400, detail="Invalid filename")
    fpath = os.path.join(STATIC_DIR, "fonts", filename)
    if not os.path.isfile(fpath):
        raise HTTPException(status_code=404, detail="Font file not found")
    media_type = "font/woff2" if filename.endswith(".woff2") else "text/css; charset=utf-8"
    return FileResponse(
        fpath,
        media_type=media_type,
        headers={"Cache-Control": "public, max-age=31536000, immutable"},
    )


@app.get("/")
def index():
    return FileResponse(os.path.join(STATIC_DIR, "index.html"), media_type="text/html; charset=utf-8")
