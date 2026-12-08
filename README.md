# ZCode App · iOS 版

[![Release](https://img.shields.io/github/v/release/huiyi9420/zcode-app?label=Release)](https://github.com/huiyi9420/zcode-app/releases)
[![Platform](https://img.shields.io/badge/iOS-16.1%2B-000000?logo=apple)](https://github.com/huiyi9420/zcode-app/releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.44.2-02569B?logo=flutter)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.12-0175C2?logo=dart)](https://dart.dev)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)

> [!IMPORTANT]
> 本仓库是 [by-yitong/zcode-app](https://github.com/by-yitong/zcode-app)（Android 原版）的 **iOS 适配分支**。默认分支 `ios` 在原版基础上补齐 iPhone / iPad 支持，并跟进 ZCode 桌面端 4.2 的账号登录协议。

ZCode（zcode.z.ai）是智谱 AI 的 AI 编程助手。本 App 是它的**移动端瘦客户端**：自身不做 AI 推理和文件读写，而是通过 WebSocket + RPC 中继，把命令转发到一台在线的 **ZCode 桌面端**，再流式渲染结果。

## 📦 下载与安装

**未签名包，不上架 App Store。** 前往 [Releases](https://github.com/huiyi9420/zcode-app/releases) 下载。每个版本提供两个文件，二者内容逐字节相同，只是后缀不同：

| 文件 | 用途 |
|------|------|
| `zcode-<版本>.tipa` | **TrollStore（巨魔）** 安装：Safari 下载后选择「用 TrollStore 打开」 |
| `zcode-<版本>.ipa` | 标准后缀，供其他安装方式使用：越狱设备直接安装，或交给自签工具重签 |

- 系统要求：**iOS / iPadOS 16.1 及以上**。灵动岛与锁屏实况依赖 Live Activities。
- 本仓库不提供签名。TrollStore 是已实测的安装路径；越狱与自签路径未逐一实测，结果取决于所用工具和证书。
- 桌面名固定为 `ZCode`，Bundle ID 固定为 `ai.zcode.zcodeapp`。新版本覆盖安装，并保留登录状态。

## ✨ 功能

| 模块 | 能力 |
|------|------|
| 📱 **iOS 适配** | 完整 iOS 工程，支持 iPhone 与 iPad；灵动岛几何按机型自适应 |
| 🌀 **灵动岛 / 锁屏实况** | 前台：环抱灵动岛显示上下文占用与套餐用量。后台：灵动岛与锁屏显示当前任务名和最新输出，长按展开，点击直达会话 |
| 🔐 **账号登录** | 内嵌浏览器登录智谱账号，再选择已登录的桌面端设备（桌面端 4.2 协议） |
| 💬 **对话** | 流式回复、变更前确认 / 自动编辑两种模式、`/` 命令面板、模型选择 |
| 🌊 **工作流进度** | 桌面端工作流的步骤与当前进度可视化 |
| 🖼️ **文件预览** | Markdown 渲染，支持 Mermaid 图（离线渲染） |
| 🌐 **内置浏览器** | 会话内链接在 App 内打开，支持回退、加载进度和跳转 Safari |
| 🧩 **能力管理** | 技能、子智能体、MCP 服务器、命令、钩子、插件 |
| 🔀 **Git** | 分支与变更列表、diff 查看 |
| 📊 **用量统计** | GLM Coding Plan 用量（5 小时 / 周窗口）与上下文占用 |
| 🔍 **全局搜索** | 快速跳转 |
| ⚙️ **设置** | 浅色 / 深色 / 跟随系统三种主题 |

连接稳定性另有一组改进：指数退避加抖动；鉴权类失败立即停止重试；网络恢复或 Wi-Fi 与蜂窝切换时立即重连。

## 🚀 首次使用

桌面端 4.2 起，远程连接改用**账号认证**，旧的「粘贴连接地址 / 扫码」入口已停用。

1. 在 ZCode 桌面端登录智谱账号，并保持在线。
2. 打开 App，进入**账号登录**，在内嵌浏览器里登录同一个智谱账号。
3. 在**设备选择**页选中你的桌面端。
4. 选择工作区，开始对话。

## 🛠️ 从源码构建

环境：Flutter 3.44.2 / Dart 3.12（以 `.metadata` 为准）、Xcode、CocoaPods。

```bash
flutter pub get
flutter analyze
flutter test
tool/build_tipa.sh   # 产出 dist/zcode-<版本>.tipa 与 dist/zcode-<版本>.ipa
```

`tool/build_tipa.sh` 读取 `pubspec.yaml` 的版本号，执行未签名的 Release 构建，并校验产物。`third_party/` 下 vendored 了 `file_picker` 及其 iOS 依赖，构建不需要直连 GitHub。

## 🧭 与上游的关系

| 分支 | 内容 |
|------|------|
| `ios`（默认） | 本仓库的全部内容：iOS 工程、跨平台改进、桌面端 4.2 协议适配 |
| `main` | 跟随上游 Android 原版 |

- 跨平台通用的连接稳定性修复已单独提交给上游：[by-yitong/zcode-app#2](https://github.com/by-yitong/zcode-app/pull/2)。
- iOS 发布使用 `ios-v<版本>` 标签。`v<版本>` 标签属于上游的 Android 版本。
- 协议细节见 `docs/`：`v4-API协议规格.md`、`v4-wire-format.md`、`API协议规格.md`、`网页端逆向.md`。Android 原版说明见[上游 README](https://github.com/by-yitong/zcode-app#readme)。

## ⚠️ 说明

- **非官方项目。** 所有协议均为逆向实测，不是官方文档。本项目与智谱 AI 官方无关。
- **桌面端必须在线。** 桌面端离线时，对话无法工作。
- **未签名分发。** 安装包需要 TrollStore 或越狱环境，或自行重签。

## 📄 许可

[MIT License](./LICENSE) — Copyright © 2026 zcode-app contributors。

ZCode、智谱 AI、GLM 等名称版权归相应所有方所有。
