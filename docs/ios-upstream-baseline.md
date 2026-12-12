# 共享源码基线与 iOS 发布

此分支同步社区 [v1.4.5](https://github.com/by-yitong/zcode-app/releases/tag/v1.4.5)
（`394abb9`），不跟随上游 Android 发布编号。iOS 的现有 `1.2.3`、
`ios-v*` 发布标签规则和构建入口维持不变，本次不发布安装包。

- Android 和 iOS 使用同一套 Flutter 账号/Relay、工作区、会话、文件与统计代码。
  保留原 fork 较新的扫码、粘贴链接及配对诊断，作为双平台共享实现，
  不是 iOS 专用协议分叉。
- iOS 保留 Xcode 工程、灵动岛、深链、iPad 宽屏布局、
  vendored iOS 依赖及 `tool/build_tipa.sh`。
- Android APK 更新和悬浮窗只对 Android 启用。不同步上游 Android 发布工作流，
  不导入上游调研期间保存的网站请求与构建证据。
- 后续以相同上游 tag 为基线，先更新共享协议及 UI，再逐项复查平台入口。
  验收覆盖扫码/粘贴、工作区导航和文件变更、Wi-Fi/蜂窝切换及 iOS 灵动岛。
