<div align="center">

<img src="docs/images/banner.png" alt="Obsidian Star App Banner" width="100%" />

# 星图笔记 · Obsidian Star App

**把你的自托管 Obsidian 知识库变成一颗随手可转的 3D 立体星球，随时随地 120Hz 丝滑翻阅闪卡**

[![Build Android APK](https://github.com/chengguihub/obsidian-star-app/actions/workflows/build-android.yml/badge.svg)](https://github.com/chengguihub/obsidian-star-app/actions/workflows/build-android.yml)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-0.115-009688?logo=fastapi&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Ready-2496ED?logo=docker&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-9C8862.svg)](LICENSE)

</div>

---

> [!NOTE]
> 这是一套完整的**前后端开源方案**：包含对接 S3 对象存储的轻量 Docker 后端（附带自适应手机网页版），以及专为安卓高刷屏（120Hz）打造的 **Flutter 原生客户端**。桌面端照常用 Obsidian + `remotely-save` 写笔记，手机端无需折腾文件同步目录，装上即读、随手速记、秒开全库。

## ✨ 界面预览

<div align="center">
  <img src="docs/images/preview.png" alt="Obsidian Star App 界面预览：3D 知识星球、暖炭沙金闪卡、宣纸护眼主题" width="100%" />
</div>

## 🌟 核心亮点

- **🪐 真 3D 交互知识星球**：纯原生 Flutter `CustomPainter` 实时渲染，按文件夹自动聚拢成星座。支持单指惯性旋转、双指缩放、按深度虚实辉光，点击任意节点触发轻微震动、平滑旋转居中并高亮关联双链，底部直接预览正文并一键跳转。支持「已链接 / 全库星球 / 当前局部」三种星图视角。
- **⚡ 120Hz 原生滑卡 + 离线秒开**：全库笔记缓存在本地，断网也能毫秒级全文搜索与翻卡；切回前台自动与后端静默增量同步。支持 `[[双链]]` 站内直跳。
- **✍️ 停笔自动保存 + 防覆盖保护**：卡片内直接编辑 Markdown，停笔 2 秒自动回传 S3；本地自动留存草稿，遇到电脑端刚改过的文件自动触发 `ETag` 冲突提醒（HTTP 409），绝不悄无声息覆盖笔记。内置快速「收件箱速记」一键落盘。
- **🎨 7 套精选护眼主题**：默认采用 **Obsidian 暖炭沙金**（`#1F1F1F / #9C8862`），另内置清透白、日常宣纸、墨水暖灰、深夜暖炭、深夜松针、OLED 纯黑，并支持 14–22 号字号自由调节。
- **🔐 轻量安全接入**：后端支持配置 `APP_API_TOKEN`（`Authorization: Bearer` / `X-App-Token`），在保留网页端前置门禁（如 Authelia）体验的同时，让原生 App 填写一次钥匙即可安全直连。

## 🏗️ 系统架构

```mermaid
flowchart LR
    PC["桌面端 Obsidian<br/>(remotely-save 插件)"] <-->|"S3 同步"| S3["S3 对象存储<br/>(MinIO / Garage / RustFS)"]
    S3 <-->|"增量拉取 & ETag 校验"| API["FastAPI 服务端 (server/)<br/>Docker · 端口 18200"]
    API <-->|"REST + APP_API_TOKEN"| APP["Flutter 原生 App (app/)<br/>3D 星球 · 离线缓存 · 120Hz 闪卡"]
    API <-->|"同源访问 / 前置认证"| WEB["内置 Web 闪卡页<br/>(server/static/)"]
```

## 🚀 快速开始

### 1. 部署服务端（`server/`）

1. 复制环境变量模板并填写你的 S3 与令牌配置：

   ```bash
   cd server
   cp .env.example .env
   ```

   重点配置项（`.env`）：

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

2. 使用 Docker Compose 一键启动：

   ```bash
   docker compose up -d --build
   ```

   服务默认监听 `18200` 端口：
   - `GET /health`：健康检查与当前缓存笔记数
   - `GET /api/cards?scope=featured|all`：获取闪卡列表与正文
   - `GET /api/graph`：获取知识星图节点与 `[[双链]]` 关系
   - `PUT /api/note`：更新笔记（支持 `expected_etag` 防冲突）
   - `POST /api/inbox`：写入收件箱速记

### 2. 下载 Android APK（无需本地装环境）

本仓库已配置 GitHub Actions 自动编译（[.github/workflows/build-android.yml](.github/workflows/build-android.yml)）：

1. 打开仓库顶部的 **Actions** → **Build Android APK** → 点击最新一次绿灯构建记录。
2. 在页面底部的 **Artifacts** 下载 **`obsidian-star-android-apk`**，解压得到 `app-release.apk` 直接安装到手机。
3. 每次推送 `v*` 标签（如 `v1.0.0`）也会自动在 **Releases** 页面生成带 APK 附件的正式版本。

### 3. 手机 App 连接设置

1. 打开手机上的「**星图笔记**」，点击右上角 **设置图标**。
2. 填入 **服务器地址**（例如 `https://your-domain.example.com`）和 **App 访问令牌**（对应服务端 `.env` 的 `APP_API_TOKEN`）。
3. 点击 **测试连接** 确认连通后，点击 **立即全量同步** 即可把笔记拉入本地离线库。

## 📂 目录结构

```text
obsidian-star-app/
├── .github/workflows/
│   └── build-android.yml         # 云端自动执行 analyze / test / build apk
├── docs/images/
│   ├── banner.png                # 项目封面图
│   └── preview.png               # 三端主题界面预览图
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
│   │   ├── theme/app_themes.dart # 7 套护眼配色与星团语义色板
│   │   ├── services/             # API 请求与离线缓存/草稿保护
│   │   ├── screens/              # 主页面与设置页
│   │   └── widgets/              # 3D 星球、物理滑卡、秒搜、速记、编辑器
│   ├── test/widget_test.dart
│   └── pubspec.yaml
├── LICENSE                       # MIT License
└── README.md
```

## 📄 开源协议

本项目基于 [MIT License](LICENSE) 开源，欢迎自建部署与二次定制。
