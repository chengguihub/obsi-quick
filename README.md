# 快曜（ObsiQuick）

**专为解决「手机上用 Obsidian 太重、太慢、太麻烦」而生的轻量原生工具**

[![Build Android APK](https://github.com/chengguihub/obsi-quick/actions/workflows/build-android.yml/badge.svg)](https://github.com/chengguihub/obsi-quick/actions/workflows/build-android.yml)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-0.115-009688?logo=fastapi&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Ready-2496ED?logo=docker&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-9C8862.svg)](LICENSE)

---

## 为什么要做快曜？

Obsidian 在电脑上很强，但一拿到手机上往往变成负担：
- **启动慢、界面太重**：只想掏出手机查一句话、看一条原则，结果等插件加载半天，满屏菜单按钮无从下手。
- **翻找和调用太麻烦**：在层层文件夹里点来点去，不如像刷卡片一样顺手翻看和检索。
- **随手速记步骤太多**：突然有个想法想记进收件箱，打开软件→新建→选目录→起文件名，念头早就跑了。
- **手机端同步总提心吊胆**：本地文件同步插件配置复杂，稍不留神就担心把电脑端刚改好的笔记覆盖掉。

**快曜的思路很直接：电脑继续用完整的 Obsidian 写，手机上只留“秒开、秒搜、翻卡查看、随手速记”这几件高频事。**

---

## 核心功能

- **⚡ 本地离线秒开 + 毫秒级全文秒搜**：全库笔记直接缓存在手机本地，没网也能零延迟打开翻看、按关键词或目录筛选；切回前台自动与服务端静默增量同步。
- **🃏 120Hz 闪卡式快速浏览与调用**：像刷卡片一样左右滑看笔记，支持 `[[双链]]` 点击直接跳到关联笔记，单手就能快速调阅常用观点、比喻和收件箱。
- **✍️ 零负担速记与防覆盖编辑**：底部一键呼出速记框直接写入收件箱；卡片内随时修改，停笔 2 秒自动保存回传，本地留存防丢草稿，并带 `ETag` 冲突校验（HTTP 409），避免覆盖电脑端刚改过的内容。
- **🧩 可自定义底部快捷栏**：底栏可自选 1～4 个按钮并调整顺序（搜索 / 目录 / 星图 / 漫游 / 主题），**同步按钮固定在首页右上角**（云朵图标，同步中显示转圈、从未同步时带小圆点），不再占用底栏位置。左上角还有一颗「精选 / 全部」切换按钮，精选池由服务端 `FEATURED_FOLDERS` 决定，离线也能筛。
- **🪶 超长笔记不再卡死**：单篇超过 1.2 万字的笔记改为按空行分块、滚到哪渲染到哪（代码块不会被切开），搜索结果与双链跳转一律瞬时定位，不再跨页播放翻页动画。
- **🎨 7 套护眼配色主题**：默认采用 **Obsidian 暖炭沙金**（`#1F1F1F / #9C8862`），另内置清透白、日常宣纸、墨水暖灰、深夜暖炭、深夜松针、OLED 纯黑，字号 14–22 自由调节。
- **🔐 轻量直连鉴权**：后端支持配置 `APP_API_TOKEN`（`Authorization: Bearer` / `X-App-Token`），手机端填一次密钥即可安全直连，同时不影响网页端原有前置门禁。
- **🪐 附属功能 · 3D 关系星图**：顺带提供一个可拖拽旋转的立体星图视图（支持「已链接 / 全库 / 当前局部」视角切换），方便偶尔按关联脉络串着看笔记。

---

## 系统架构

```mermaid
flowchart LR
    PC["桌面端 Obsidian<br/>(remotely-save 插件)"] <-->|"S3 同步"| S3["S3 对象存储<br/>(MinIO / Garage / RustFS)"]
    S3 <-->|"增量拉取 & ETag 防覆盖"| API["FastAPI 服务端 (server/)<br/>Docker · 端口 18200"]
    API <-->|"REST + APP_API_TOKEN"| APP["快曜 Flutter 原生 App (app/)<br/>离线缓存 · 秒搜 · 闪卡 · 速记"]
    API <-->|"同源访问 / 前置认证"| WEB["内置手机网页版<br/>(server/static/)"]
```

---

## 快速开始

### 1. 部署服务端（`server/`）

服务端直接连接你现有的 Obsidian S3 同步桶（支持 MinIO / Garage / RustFS 等兼容 S3 接口的存储）：

```bash
cd server
cp .env.example .env
```

编辑 `.env` 填入你的 S3 信息与 App 访问密钥：

```env
S3_ENDPOINT=http://127.0.0.1:3900
S3_REGION=us-east-1
S3_BUCKET=obsidian-sync
S3_ACCESS_KEY=your-s3-access-key
S3_SECRET_KEY=your-s3-secret-key

# 建议生成随机长令牌: openssl rand -hex 24
APP_API_TOKEN=change-me-to-a-random-token
# 公网裸露部署建议设为 true；前置了 Authelia 等反向代理可设为 false
REQUIRE_API_TOKEN=false
ALLOW_PROXY_COOKIE=true
REFRESH_INTERVAL_SEC=120
```

启动服务：

```bash
docker compose up -d --build
```

默认监听 `18200` 端口：
- `GET /health`：健康检查与当前缓存笔记数
- `GET /api/cards?scope=featured|all`：获取卡片数据与正文
- `GET /api/graph`：获取笔记双链关系（供附属星图视图使用）
- `PUT /api/note`：更新笔记（带 `expected_etag` 冲突检查）
- `POST /api/inbox`：写入收件箱速记

### 2. 下载 Android APK（GitHub 云端自动编译）

仓库内置 [build-android.yml](.github/workflows/build-android.yml)，无需本地安装 Android Studio：

1. 打开仓库顶部的 **Actions** → **Build Android APK** → 点击最新一次绿灯构建记录。
2. 在页面最下方的 **Artifacts** 下载 **`obsi-quick-android-apk`**，解压出 `app-release.apk` 直接安装到手机。
3. 推送 `v*` 标签（如 `v1.0.0`）时，会自动在 **Releases** 页面生成带 APK 附件的正式版本。

### 3. 手机端连接配置

1. 打开手机上的「**快曜**」，点击右上角 **设置图标**。
2. 填入 **服务器地址**（例如 `https://your-domain.example.com`）和 **App 访问令牌**（与服务端 `.env` 的 `APP_API_TOKEN` 一致）。
3. 点击 **测试连接** 确认连通后，点击 **立即全量同步** 即可离线秒开使用。

---

## 目录结构

```text
obsi-quick/
├── .github/workflows/
│   └── build-android.yml         # 云端自动执行 analyze / test / build apk
├── server/                       # FastAPI 服务端 + 网页版闪卡
│   ├── app.py
│   ├── Dockerfile
│   ├── docker-compose.yml
│   ├── .env.example
│   └── static/
├── app/                          # Flutter 原生客户端
│   ├── lib/
│   │   ├── main.dart
│   │   ├── models/note.dart      # 笔记模型与双链解析
│   │   ├── theme/app_themes.dart # 7 套护眼配色主题
│   │   ├── services/             # API 请求与离线缓存/草稿保护
│   │   ├── screens/              # 主界面与设置页
│   │   └── widgets/              # 闪卡阅读、秒搜、速记、编辑器、附属 3D 星图
│   ├── test/widget_test.dart
│   └── pubspec.yaml
├── LICENSE                       # MIT License
└── README.md
```

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
