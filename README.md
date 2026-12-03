# 快曜（ObsiQuick）

**专为解决「手机上用 Obsidian 太重、太慢、太麻烦」而生的轻量原生工具**——
不用服务器也能用：数据放在手机本地文件夹、云盘 WebDAV，或者你自己搭的服务端，三选一。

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
- **🔌 三种数据来源随手换**：**本地文件夹**（零服务器，直接读手机里的库）、**云盘 WebDAV**（坚果云 / Nextcloud / 群晖）、**自建服务端**（连 S3，支持 `APP_API_TOKEN` 鉴权）。换来源只是换数据放在哪，界面和功能完全一致；切换时会自动清旧缓存，不会把两个库混在一起。
- **🪐 附属功能 · 3D 关系星图**：顺带提供一个可拖拽旋转的立体星图视图（支持「已链接 / 全库 / 当前局部」视角切换），方便偶尔按关联脉络串着看笔记。

---

## 三种用法，挑最省事的那种

快曜只做一件事：**读你的 Obsidian Markdown，让你在手机上秒开、秒搜、随手记。**

至于 Markdown 存在哪，你说了算：

| 方式 | 需要准备什么 | 适合谁 |
|---|---|---|
| **① 本地文件夹**（最简单） | 什么都不用装，把库放到手机上就行 | 绝大多数人 |
| **② 云盘 WebDAV** | 一个支持 WebDAV 的网盘（坚果云等） | 想手机电脑自动同步的人 |
| **③ 自建服务端** | 一台能长期开机的机器 + Docker | 有 NAS、想自己握数据的人 |

三种方式功能完全一样（秒开、秒搜、闪卡、速记、双链、星图），换方式只是换数据放在哪。

```mermaid
flowchart LR
    APP["快曜 App（手机）"]

    L["① 手机本地文件夹"]
    W["② 云盘 WebDAV<br/>坚果云 / Nextcloud / 群晖"]
    S["③ 自建服务端<br/>Docker · FastAPI"]
    S3["S3 对象存储<br/>MinIO / Garage / RustFS"]
    PC["电脑端 Obsidian"]

    APP -->|直接读写| L
    APP -->|直连| W
    APP -->|REST + Token| S
    S <-->|增量拉取| S3
    S3 <-->|remotely-save| PC
    PC <-->|Syncthing / 网盘客户端| L
    PC <-->|WebDAV 同步| W
```

---

## 快速开始

### 第 0 步：装 App

1. 打开仓库右侧 **Releases**，下载最新的 `obsi-quick-vX.Y.Z.apk`。
2. 传到手机上安装（首次需要允许「安装未知来源应用」）。

### 方式一：本地文件夹（推荐，零服务器）

1. 把 Obsidian 库文件夹放到手机上，例如 `/storage/emulated/0/Documents/我的笔记库`。
   - 想跟电脑同步：装个 Syncthing，或用坚果云/OneDrive 客户端把这个文件夹同步过来，都行。
2. 打开快曜 → 右上角 **设置** → 数据来源选 **本地文件夹**。
3. 点 **选择文件夹**，首次会要求「所有文件访问权限」，授权后选中你的库目录。
4. 点 **立即同步**，完事。

> 手机与电脑之间怎么同步不归快曜管，它只负责读写这个文件夹。

### 方式二：云盘 WebDAV

以坚果云为例（Nextcloud、群晖、阿里云盘 WebDAV 同理）：

1. 坚果云网页版 → **账户设置 → 安全选项 → 添加应用密码**，拿到一串专用密码。
2. 快曜 → 设置 → 数据来源选 **云盘 WebDAV**。
3. 地址填 `https://dav.jianguoyun.com/dav/你的笔记库文件夹名`，账号填登录邮箱，密码填**应用密码**。
4. 点 **测试读取** 确认能连上，再点 **立即同步**。

> 首次同步会逐篇下载，库很大时慢一些（受云盘限速影响），之后有本地缓存，秒开。

### 方式三：自建服务端（给想自己握数据的人）

服务端直接连你现有的 Obsidian S3 同步桶（MinIO / Garage / RustFS 等）：

```bash
cd server
cp .env.example .env
# 编辑 .env 填入 S3 信息与 APP_API_TOKEN
docker compose up -d --build
```

`.env` 关键项：

```env
S3_ENDPOINT=http://127.0.0.1:3900
S3_REGION=us-east-1
S3_BUCKET=obsidian-sync
S3_ACCESS_KEY=your-s3-access-key
S3_SECRET_KEY=your-s3-secret-key

# 随机长令牌：openssl rand -hex 24
APP_API_TOKEN=change-me-to-a-random-token
# 公网裸露部署建议 true；前置了 Authelia 等反代可 false
REQUIRE_API_TOKEN=false
ALLOW_PROXY_COOKIE=true
REFRESH_INTERVAL_SEC=120
```

启动后监听 `18200`：

- `GET /health`：健康检查与当前缓存笔记数
- `GET /api/cards?scope=featured|all`：卡片数据与正文
- `GET /api/graph`：双链关系
- `PUT /api/note`：更新笔记（带 `expected_etag` 冲突检查）
- `POST /api/inbox`：写入收件箱速记

手机端：设置 → 数据来源选 **服务端** → 填地址与 App 访问令牌 → 测试读取 → 立即同步。

### 自己编译 APK（可选）

仓库内置 [build-android.yml](.github/workflows/build-android.yml)，无需本地装 Android Studio：推送到 `main` 会自动跑静态检查 + 测试 + 打包，推送 `v*` 标签会在 Releases 生成带 APK 的正式版本。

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
│   │   ├── models/note.dart              # 笔记模型、双链解析、Markdown 预处理
│   │   ├── theme/app_themes.dart         # 7 套护眼配色主题
│   │   ├── services/
│   │   │   ├── note_source.dart          # 数据源统一接口 + 卡片解析（与服务端一致）
│   │   │   ├── local_folder_source.dart  # 本地文件夹（零服务器）
│   │   │   ├── webdav_source.dart        # 云盘 WebDAV
│   │   │   ├── api_service.dart          # 自建服务端（REST）
│   │   │   ├── storage_service.dart      # 配置、离线缓存、草稿防丢
│   │   │   └── update_service.dart       # App 内检查更新
│   │   ├── screens/                      # 主界面与设置页
│   │   └── widgets/                      # 闪卡阅读、秒搜、速记、编辑器、目录选择器、3D 星图
│   ├── test/widget_test.dart
│   └── pubspec.yaml
├── LICENSE                       # MIT License
└── README.md
```

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
