# ZCode App · iOS 版

[![Release](https://img.shields.io/github/v/release/huiyi9420/zcode-app?label=Release)](https://github.com/huiyi9420/zcode-app/releases)
[![Platform](https://img.shields.io/badge/iOS-16.1%2B-000000?logo=apple)](https://github.com/huiyi9420/zcode-app/releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.44.2-02569B?logo=flutter)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.12-0175C2?logo=dart)](https://dart.dev)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)

> [!IMPORTANT]
> 本仓库是 [by-yitong/zcode-app](https://github.com/by-yitong/zcode-app)（Android 原版）的 **iOS 适配分支**。默认分支 `ios` 在原版基础上补齐 iPhone / iPad 支持，协议层与上游 Android 版保持对齐（桌面端 3.16 起的账号登录与中继协议）。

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

## 最近一次更新

**[iOS 1.2.8 正式版](https://github.com/huiyi9420/zcode-app/releases/tag/ios-v1.2.8) · 构建 12819**

- 聊天里的表格现在能单独看、复制和分享 CSV；从回复可分叉会话，任务列表可按条件筛选。
- 底部胶囊可看活跃、刚结束和历史活动。执行过程向上展开，工作提示可选风格，默认关闭。
- 用文件名或路径找文件。桌面端支持时，也能打开、分享历史工作流报告；不支持时会明确提示。

[完整更新日志（含测试版）](CHANGELOG.md)

## 已实现

| 模块 | 公开正式版能力 |
| --- | --- |
| iOS 与远控 | iPhone/iPad；账号登录（BigModel / Z.ai）、扫码、粘贴链接、选择电脑；连接恢复与网络切换重连 |
| 聊天与任务 | 流式对话、模型与权限选择、提问和审批、命令和附件；搜索与筛选任务、分叉会话、查看及归档历史；执行过程默认折叠；表格可预览、复制、分享 CSV |
| 工作流与子智能体 | 查看当前和历史工作流、阶段、运行事件和可打开的子智能体会话；底部活跃、已结束与历史入口；符合条件的后台任务可按需看只读输出 |
| 文件与 Git | 浏览文件树；桌面端支持时可按文件名或路径搜索全工作区，否则只搜已加载条目；预览 Markdown、Mermaid、离线 HTML、图片、音视频，支持分享及转交其他 App；查看 Git 变更和 diff、分支、暂存及提交操作 |
| 原生能力 | 灵动岛和锁屏实况、系统分享、深浅色；用量与上下文占用 |

## 待实现与验证

| 状态 | 功能 |
| --- | --- |
| 依赖桌面端能力 | 全工作区文件名／路径搜索、历史工作流报告预览与分享、插件列表和只读后台输出均受已连接桌面端能力与权限限制 |
| 待验证官方远控能力 | 交互终端、桌面重启后的后台任务历史输出、选目录新建项目；先确认授权、会话和主机身份，再开启入口 |
| 后续迭代 | 继续逐项验证插件管理；[定时任务：手机只管理、电脑执行](docs/ios-scheduled-tasks.md)，待桌面开放授权接口 |
| 实验 | iPhone Duo 宽窄屏布局与分屏；尚无真机验证，不作为发布承诺 |

以上为当前计划，并非承诺支持或发布时间。桌面端和官方网页支持的操作，仍需确认当前账号与远控接口可用。

## 🚀 首次使用

桌面端 3.16 起，远程连接改用**账号认证**。App 与桌面端登录的必须是**同一个账号**：桌面端用 BigModel 登录，App 就选 BigModel 并登录同一个账号。账号不一致时，App 里看不到任何设备。二维码里只有设备编号、不含登录凭据，所以关联前需要登录一次；桌面端的「移动端远程控制」面板上也是这样要求的。

在桌面端登录并打开「移动端远程控制」（面板显示「等待手机连接」），然后在 App 里三选一：

- **扫码关联桌面端**（推荐）：扫桌面端面板里的二维码。未登录时会先跳到账号授权，授权完成自动连接。这条路不依赖设备列表。
- **粘贴链接**：不方便扫码时，在桌面端面板点「复制链接」，再到 App 里粘贴。与扫码等价。
- **账号登录**：选择账号体系并授权 → 在设备列表里点选你的电脑。账号体系的叫法与桌面端登录页一致（「连接 BigModel 继续使用」/「连接 Z.ai 继续使用」）。

连不上时，App 会把原因写在页面顶部：账号不一致可以直接改用另一个账号体系登录，桌面端离线可以重试。扫码或粘贴链接发起的连接，换账号登录成功后会自动回到刚才那台桌面端，不用再去列表里选。设备列表为空时会自动刷新。页面上的「复制诊断信息」可以导出账号体系、设备列表的返回情况和失败原因，只含标识尾号，不含凭据。带 `hash` 的旧版二维码属于另一套链路，对 3.16 及以上的桌面端无效；请扫桌面端当前显示的二维码。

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
- 协议细节见 `docs/`：`v4-API协议规格.md`、`v4-wire-format.md`、`API协议规格.md`、`网页端逆向.md`、`v4-账号登录与扫码配对.md`。Android 原版说明见[上游 README](https://github.com/by-yitong/zcode-app#readme)。

## 问题反馈

iPhone / iPad 安装与使用问题请到 [iOS 社区版 Issues](https://github.com/huiyi9420/zcode-app/issues) 反馈。请写明 App 版本及构建号、设备及系统版本、桌面端版本、预期与实际结果，以及最短复现步骤。请勿附上完整日志、配对链接、凭据或私有项目内容。

## ⚠️ 说明

- **非官方项目。** 所有协议均为逆向实测，不是官方文档。本项目与智谱 AI 官方无关。
- **桌面端必须在线。** 桌面端离线时，对话无法工作。
- **未签名分发。** 安装包需要 TrollStore 或越狱环境，或自行重签。

## 📄 许可

[MIT License](./LICENSE) — Copyright © 2026 zcode-app contributors。

ZCode、智谱 AI、GLM 等名称版权归相应所有方所有。
