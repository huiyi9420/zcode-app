# AGENTS.md

给 ZCode 智能体的项目导览。深度架构文档见 `CLAUDE.md` 与 `docs/`，本文件记录当前状态、iOS 打包目标与 CLAUDE.md 未覆盖/已过时的事实。

## 项目是什么

`zcode_app`：ZCode（智谱 AI 编程助手 zcode.z.ai）的 Flutter 移动**瘦客户端**。通过逆向工程的 WebSocket + 二进制 RPC Relay 协议，把命令转发到在线的桌面 Host 进程并渲染流式结果。克隆自 `github.com/by-yitong/zcode-app`（MIT，Android 原版）。**iOS 版已公开在 fork [`huiyi9420/zcode-app`](https://github.com/huiyi9420/zcode-app)（默认分支 `ios`，2026-12-08）**，安装包走 GitHub Release。**版本规则（用户定，2026-10-07）：从 1.0.0 起用三段语义化版本（主.次.修订），不带 `+构建号` 后缀；每次打包迭代先递增 pubspec.yaml 的 version（1.0.0 → 1.0.1 → 1.1.0…），与上游 Android 的版本号不同线；历史包留在 `dist/`，可随时回滚重装。**

## 当前主线任务：打 iOS 未签名 IPA（TrollStore/越狱安装）

- 目标设备 iOS 17.0，通过巨魔(TrollStore)或越狱安装**未签名** IPA，不上架商店。
- 用户说的「基于 iOS 16 SDK 构建」实际落点是 **deployment target（MinimumOSVersion）= 16.1**（16.0 加上 Live Activities 的 16.1 要求）：本机 Xcode 27 只有 iOS 27 SDK，用新 SDK + 低 deployment target 构建的包在 iOS 17.0 上可正常安装运行；装老 Xcode 14 拿 iOS 16 SDK 既无必要也不兼容当前 macOS。不要往「降级 Xcode」方向走。
- 未签名 IPA 路线：**一律用 `tool/build_tipa.sh`**（读 pubspec 语义化版本并拒绝 `+build` 旧格式 → 显示名恒定 `ZCode`、双 target bundle id 恒定注入 `ai.zcode.zcodeapp`（扩展 `.widgets` 联动）→ `flutter build ios --no-codesign --release`（镜像 env 内置，完整日志 `build/ios-build.log`）→ 校验产物 id/名称 → 归档 **`dist/zcode-<ver>.tipa` 与同内容的 `dist/zcode-<ver>.ipa`**，同名自动加 `-HHMM` 保留历史）。**覆盖安装（用户定稿）：**桌面名与 Bundle ID 都不带版本号 → 新版覆盖旧版、数据容器共享（登录态保留）；回滚就把 `dist/` 里的旧包重装。**打包迭代纪律：先递增 pubspec 版本号再跑脚本。** 需要 entitlements 时用 ldid 注入（TrollStore 支持提权）。两种后缀内容逐字节相同：`.tipa` 是 TrollStore 约定，`.ipa` 供越狱安装或自行重签。

### 发布到 GitHub Release（2026-12-08 起）

- **仓库关系**：remote `fork` = `huiyi9420/zcode-app`（`ios` 为默认分支，推送目标）；remote `origin` = 上游 `by-yitong/zcode-app`（只读，改动一律走 PR，如已提交的 PR #2 连接稳定性）。
- **流程**：递增 pubspec 版本 → `tool/build_tipa.sh` → 验包（未签名 / id / 版本 / MinimumOSVersion / 凭据模式扫描）→ commit → `git push fork ios` → `gh release create ios-v<ver> dist/zcode-<ver>.tipa dist/zcode-<ver>.ipa`。**两种后缀都要上传**（用户 2026-12-08 要求）。
- **标签必须用 `ios-v<ver>`**：`v<ver>` 是上游 Android 的发布标签（fork 已带 v1.1.0~v1.4.3），裸 `v1.2.0` 会与 Android 版撞名。
- **发布前必须用干净检出验证可构建**：`git worktree add --detach <tmp> HEAD && cd <tmp> && flutter pub get && tool/build_tipa.sh`。教训（2026-12-08）：`.gitignore` 里未锚定的 `linux/` 把 `third_party/file_picker/lib/src/linux/` 排除出提交，已推送的分支克隆后**任何平台都构建失败**（Flutter 插件注册表引用全平台 Dart 插件类）；规则已锚定为 `/linux/`。新增忽略规则时用 `git status --ignored` 核对 `third_party/`。
- **Xcode 工程版本行随提交一起递增**：`tool/build_tipa.sh` 会把 pubspec 的版本注入 `project.pbxproj` 的 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`（每个 target 配置两行，共 16 行）。把这 16 行一并提交，再从该提交做干净构建——否则仓库里的工程版本落后于 pubspec。
- **验包判据（1.2.1 起实测）**：本地编译的组件（Runner、Widgets 扩展、插件框架）**完全未签名**，引擎自带的三个框架是 ad-hoc——两者都合规，任何组件带 `TeamIdentifier` 才算失败。原生二进制里有 Xcode 记录的 pub-cache / DerivedData 编译路径（含主目录名，属正常），Dart 快照与资源文件里不得出现本机路径。泛化的 `d_[A-Za-z0-9]{20,}` 会撞上 C++/Swift 符号修饰名和图标字体的字形名，只扫 Dart 侧；已知个人标识用精确匹配扫全部文件。
- **简介**：首页 `README.md` 即 iOS 版简介（原 `README-ios.md` 已并入）；改动功能描述前先在源码里核对，只写能对应到实现的能力。仓库描述同步用 `gh repo edit huiyi9420/zcode-app --description`。

### iOS 前置状态（2026-10-06 勘察）

| 项                | 状态                                                                                                                                                                                                                              |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `ios/` 目录        | **已生成并配置**（deployment target **16.1**（Live Activities 要求）、BundleID 恒定 `ai.zcode.zcodeapp`（扩展 `ai.zcode.zcodeapp.widgets`）、相机/相册权限、图标、**ZcodeWidgets 扩展 target**（灵动岛 Live Activity）、`NSSupportsLiveActivities` + `zcode://` URL scheme，2026-10-07） |
| Flutter SDK      | **已安装**：`/Users/zhaolulu/development/flutter`（3.44.2 stable，revision c9a6c484 与 `.metadata` 锁定一致，2026-10-06 装）。尚未加入 shell PATH                                                                                                  |
| Xcode 27.0       | ✓（iOS 27 SDK）                                                                                                                                                                                                                   |
| CocoaPods 1.17.0 | ✓                                                                                                                                                                                                                               |
| 模拟器 runtime      | iOS 16.4 / 17.4 可用于兼容性实测                                                                                                                                                                                                        |

### iOS 已知坑

- **`flutter_overlay_window` 是 Android-only 插件**（且走 `third_party/flutter_overlay_window` 本地补丁，`dependency_overrides` 生效）。它在 `main.dart`、`pip_service.dart`、`notification_service.dart`、`chat_screen.dart` 等核心链路被直接 import——iOS 上**能编译**（Dart 侧平台无关），但画中画/悬浮窗相关调用运行时是 no-op 或抛 MissingPluginException。只有 `main.dart`、`display_service.dart`、`chat_screen.dart` 有 `Platform.isAndroid` 门控，`pip_*`/notification 链路未完全门控，接入 iOS 后先补门控再实测。
- `mobile_scanner`（扫码登录）需要 Info.plist 加 `NSCameraUsageDescription`；`image_picker` 需相册权限描述。缺了会编译通过但启动崩溃。
- `flutter_foreground_task` iOS 侧能力受限，勿假设后台行为与 Android 一致。
- `flutter_launcher_icons` 的 `ios` 已开为 `true`（pubspec.yaml），改图标后 `dart run flutter_launcher_icons` 重新生成。
- **file_picker 已本地 vendor**（`dependency_overrides` → `third_party/file_picker`，同版本 10.3.10）：其 iOS 侧依赖 GitHub 上的 DKImagePickerController，而本机直连 GitHub TLS 握手必失败（xcodebuild resolve 报 Empty reply），传递依赖一并 vendored 到 `third_party/ios/`。删掉这个 override 前先确认 GitHub 可达。`lib/src/linux/` 也必须保留（插件注册表全平台引用 Dart 插件类），缺了任何平台都构建失败。
- **模拟器机型与 runtime 配对**：iPhone-17 等新机型 create 到 iOS 17.4 runtime 会报 `Incompatible device (code 403)`，验证 iOS 17.x 用 **iPhone-15**。`simctl privacy grant notifications` 在本机 Xcode 上不支持（Operation not permitted）。
- **通知权限弹窗会盖住首屏**：`DarwinInitializationSettings` 默认请求权限，模拟器冷启动截图只能看到系统弹窗；判定启动是否完整看统一日志 `[App] 启动完成`（`xcrun simctl spawn <udid> log show --predicate 'processImagePath CONTAINS "Runner"'`）。
- **模拟器上预览个别界面（2026-12-10 做法）**：本机没有 idb，不能模拟点击。写一个临时入口 `tool/preview_*.dart`（用 `ProviderScope` 覆盖 storage / API 把界面摆到目标状态，定时轮播，**用完删掉、不提交**）→ `flutter build ios --simulator --debug -t tool/preview_xxx.dart` → `simctl install/launch` → 循环 `xcrun simctl io <udid> screenshot`，按画面上的状态标签取图。轮播时覆盖项个数必须恒定（Riverpod 断言 overrides 数量不能变，不用的给 null），换状态用带 key 的 `ProviderScope` 整体重建。widget 测试里渲染不出真实字体，目检布局要走这条路；缩略拼版看不清细节，结论以原尺寸裁图为准。

## 灵动岛 Live Activities 架构（2026-10-07，双模）

- **双模设计**：前台（App 内）＝ ChatFloatingHeader 的**岛延伸胶囊**围绕灵动岛显示上下文占用+套餐用量（纯黑 `_GlassPill` 贴岛下沿上探 10px，`iosIslandRow=24`+`iosBarHeight=44`，`effectiveBarHeight=68` 供占位/渐变引用）——因为拥有者前台时系统隐藏其 Live Activity；后台＝ Live Activity 承载。
- **后台 Live Activity 双态**：空闲＝用量摘要（紧凑态环+百分比）；**任务运行中＝任务监视**（紧凑态运行点+任务名；长按展开＝任务名+最新流式输出尾部 3 行实时刷新+双窗口进度条）。内容模型 `ZcodeUsageAttributes.ContentState`：taskName/progressText/isRunning/deepLink/contextRatio/contextText/fiveHourPct/weeklyPct，**同时编译进 Runner 和 ZcodeWidgets**。
- **链路**：ChatScreen（iOS）→ `LiveActivityService.syncTask`（0.9s 节流 + 按值去重；progressText 取最后一条 assistant 消息尾 160 字符）→ `ios/Runner/LiveActivityBridge.swift`（ActivityKit **16.1 老 API**：`request(attributes:contentState:)`/`update(using:)`/`end(using:)`——16.2 的 `ActivityContent` 在 16.1 编不过）→ `ios/ZcodeWidgets/` SwiftUI 渲染。
- **深链**：`widgetURL(state.deepLink)`（动态随 update 变化）→ AppDelegate `zcode://` 转发 → `LiveActivityService.onOpenUrl` → main 解析：`zcode://usage`→用量页；`zcode://open/chat?workspace=..&task=..`→对应会话页直达。「更多」菜单另有「用量详情」入口。
- **模拟器坑**：iOS 17.4 runtime 的灵动岛不渲染 Live Activity（活动注册成功但岛空）——**17.5 runtime 正常**（紧凑态两代设计均已视觉确认）。拥有者前台时岛隐藏自身活动（正常行为）。
- **验证岛渲染**：`flutter build ios --simulator --debug --dart-define=DEMO_LIVE_ACTIVITY=true` 装 17.5 模拟器 → 启动 4s 后 demo（任务态）自动创建，进度文本每 2.2s 推进一行（模拟流式输出）→ 切后台（`simctl launch <udid> com.apple.Preferences`）→ 截图或 `simctl io recordVideo` 录像。release/tipa 无 demo。
- **pbxproj 手术教训**：对象 ID 必须恰好 **24 位 hex**（位数不对 Xcode 静默丢弃引用，xcodeproj gem 报「unknown UUID discarded」可用来诊断）；Widget 扩展 Embed 阶段 `dstPath=""`+`dstSubfolderSpec=13`（dstPath 写 "PlugIns" 会双层嵌套）；扩展配置 `GENERATE_INFOPLIST_FILE=YES`（=NO 时 CFBundleIdentifier 不注入→「not prefixed」校验失败）。**⚠️ 本机 `plutil -extract <key> json <file>` 会把结果写回输入文件（raw 格式不会）——读 plist 一律用 python plistlib**。

## 常用命令

```bash
flutter pub get
flutter analyze          # flutter_lints；third_party/** 已在 analysis_options.yaml 排除
flutter test             # 全量
flutter test test/<file> # 单文件
dart run flutter_launcher_icons
```

Flutter 装好后建议放 PATH 并同步更新本文件。

**跑任何 flutter / dart 命令前先导出镜像环境变量**，否则 `pub get` 会重新解析依赖，`pubspec.lock` 出现几十个包的版本漂移（2026-12-08 曾被误提交一次）：

```bash
export PATH="/Users/zhaolulu/development/flutter/bin:$PATH" \
       PUB_HOSTED_URL=https://pub.flutter-io.cn \
       FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
```

## 架构（速览，细节看 CLAUDE.md）

```
UI (features/*/screens) → Riverpod 手写 providers → Repositories → RelayClient(WS) + SecureStorage
```

- Riverpod 2.x **纯手写**，无 codegen；`freezed`/`json_serializable`/`riverpod_generator` 声明了但未启用，模型是手写纯 Dart。
- `lib/core/relay/`（relay_client / rpc_codec）是心脏：**桌面端 3.16 起（4.x 相同）为 `wss://host/api/v1/remote/ws2?token=&mid=` 账号握手（`auth_init{device_sid, meta, client_ts}`，无 HMAC；心跳 `pair_status_query`）+ 自描述二进制 RPC 帧**。改协议代码前先读 `docs/v4-API协议规格.md` / `docs/v4-wire-format.md` / `docs/v4-账号登录与扫码配对.md`（`docs/API协议规格.md` 是 v3 时代的历史规格），改完用 `tool/relay_probe.dart` 等探针实测并回写文档。
- 4.2 账号链路：`lib/core/network/zcode_account_api.dart`（authorize → exchangeToken → listDevices → issueTerminalToken）→ `RelayConfig.forAccount`。连接稳定性策略在 `lib/core/network/reconnect_policy.dart`（退避 + 抖动、鉴权类失败即停、网络恢复立即重连，单测 `test/reconnect_policy_test.dart`）。**`WorkspaceListNotifier.load()` 把连接异常存进 `AsyncValue.error` 而不抛出**——读连接失败原因要从 `ref.read(workspaceListProvider).error` 取（`asHandshakeFailure`），只看 `valueOrNull` 会把一切失败显示成「暂无可用工作区」。

## CLAUDE.md 已过时的点（以本文件与代码为准）

- `tool/probe25.dart` 已不存在；现行探针是 `relay_probe.dart`、`dump_index_frames.dart`、`extract_history_pair.dart`、`proto_report.dart`、`show_plugin_rpc.dart`。
- `lib/features/` 现为 `agent / auth / chat / git / search / settings`（无 workspace、skills 目录，新增了 agent 与 git 业务域——git 工具页走独立 RPC 通道，参数需数组包裹，见 git log a168821）。
- 文档树新增 `docs/v4-*` 与 `docs/网页端逆向.md`，协议可能在向 v4 演进。
- **与上游 main 的关系（2026-12-08 核对）**：本分支从上游 `f4a3b42` 分出，之后上游 main 又走了 40+ 个提交。协议层（`zcode_account_api.dart`、`RelayConfig`、`relay_client.dart`、`workspace.dart` 模型、`app_providers.dart` 的 `WorkspaceListNotifier`、`chat_provider.dart`）已与上游 main 对齐——上游作者在日常使用中实测桌面端 3.16～3.17.2，**改协议层之前先 `git fetch origin` 对照 `origin/main`**，上游有的修复直接移植，不要凭桌面端 bundle 自己推。UI 层两边各有对方没有的功能（上游：项目文件树、使用统计页、抽屉分组；本分支：灵动岛、内置浏览器、Mermaid），整体合并是另一件事，不要顺手带进来。终端侧（ws2 握手、设备列表、登录）另有一份参考实现：官方网页端 `/remote/v4/<app_version>/` 的包，改这一层之前一并对照。
- **3.16+ 的工作区/任务列表**：bootstrap 与 workspace-list 推送只给活跃工作区、**不含 tasks**；项目列表与全局任务库靠 `window-project.readTree`（`WorkspaceListNotifier._refreshTreeTasks`，bridge 就绪后自动补拉）。跨工作区打开会话必须在 bridge-open 里带 `taskId + taskHostId` 或 `project:{projectId, hostId}`（`ChatNotifier._bridgeNavigation`），裸 `workspaceKey` 只对桌面端当前窗口里已打开的工作区有效。
- **无凭据时怎么验证连接链路**：`test/relay_handshake_wire_test.dart` 用本地模拟 ws2 中继在真实 WebSocket 上驱动 `RelayClient`（握手、拒绝、waiting、心跳帧、bootstrap），`test/workspace_list_notifier_test.dart` 用假中继验证 readTree 合并。改 `relay_client.dart` 的握手或 `WorkspaceListNotifier` 后跟着改这两个文件。登录 / 扫码 / 设备选择这一段用 dio 拦截器打桩设备列表接口：`test/connect_device_flow_test.dart`（各界面与出路）、`test/connect_failure_test.dart`（握手失败定性、诊断文本）、`test/zcode_account_api_test.dart`（接口解析）。widget 测试里改动 provider 不要放在 `dispose`（Riverpod 在 unmount 时已把 `ref` 标记为不可用，且会触发「构建期间 markNeedsBuild」断言）——在用户动作或登录成功这类确定时机清。

## 硬约束（摘自 CLAUDE.md，仍然成立）

- **登录走账号认证（桌面端 3.16 起，4.x 相同）**——手机端独立登录是厂商的要求，不是 App 自选：二维码里只有 `sid`/`mid`、没有凭据（桌面端生成时显式删掉 `hash`/`t`），ws2 只认账号签发的短时票，桌面端「移动端远程控制」面板原文就写着「手机和电脑需登录同一账号」；官方 4.2.0 网页端用同一个二维码链接扫开，首屏也是登录页（「登录后继续使用 Web 远程控制 / 请选择与电脑端相同的登录平台，并使用同一账号」，2026-12-10 用全新浏览器实测）。三条路径（`lib/features/auth/connect_device.dart`）：① **扫码关联**（主路径，不依赖设备列表）——扫桌面端二维码（`/remote/v4?sid=&mid=&name=&app_version=`，**无 hash**），未登录先授权再接力，然后直接连、由握手裁决；② **粘贴链接**——面板「复制链接」得到的地址，与扫码等价；③ 账号登录 → 设备选择页点选。三条路径最终都用账号 JWT 调 `/api/v1/remote/*` 换短时 terminal token 连 ws2。旧的「v3 URL + hash」HMAC 链路已退役。
- **设备列表按账号隔离，列表为空先按「两边登录的不是同一个账号」排查**（2026-12-10 核对 bundle：桌面端与 App 的 userId 同取换票响应的 `user.user_id`；设备记录只在换账号/站点时删除，停止远程控制不删）。桌面端只在打开「移动端远程控制」时注册设备（`POST /api/v1/remote/device`）。App 侧：设备选择页页首显示当前登录身份，空状态自动刷新并给出「改用另一个账号体系登录 / 扫码 / 粘贴链接 / 切换账号」；握手失败由 `lib/features/auth/connect_failure.dart` 的 `explainConnectFailure` 把错误码与列表旁证合并定性（官方网页端只看错误码：`AUTH_FAILED` 即账号不匹配；App 多看设备列表，为的是把「账号不一致」「二维码已刷新」「桌面端没开」的出路分开给）；扫码 / 粘贴来源的失败在旁证里带着完整目标（`ConnectEvidence.pairingTarget`），「改用 X 登录」走 `switchAccountAndRetry`——登录成功后自动回到那一台、不经过设备列表，再被拒则按「二维码已刷新」提示重新扫码（`afterProviderSwitch` 只用一次）；登录成功后的接力统一走 `continueAfterLogin`（已跳去启动页就不能再跳设备选择页——后一次 `context.go` 会覆盖前一次）；待接力的目标在关闭登录页 / 从首页或设置重新发起账号登录时必须清掉（`clearPendingScanTarget`），否则会劫持之后的登录；「复制诊断信息」导出账号体系、设备列表应答与失败原因（只含尾号）。账号体系选择页与桌面端登录页同序（BigModel 在前）、同叫法（「连接 BigModel 继续使用」/「连接 Z.ai 继续使用」）。本机排查入口：桌面端 `~/.zcode/v2/setting.json` 的 `providerFamilyDomain` 与 `webRemoteControlRelayV2Device`、`~/.zcode/v2/logs/<日期>.log` 的 `[web-remote-control] V2 device state`（`paired` → `workspace bridge active` → `sendConversationCommandV4` = 手机端完整跑通；等待期间约 60～90 秒重连一次并留日志，长时间没有日志不等于掉线）。**桌面端凭据库是加密的，不能拿来当在线探针**（直接 Bearer 调用返回 401），协议结论以桌面端 bundle 为准。
- 协议细节与未验证项见 `docs/v4-账号登录与扫码配对.md`。**两套终端链路不要混**：App 走账号链路 ws2——`auth_init` 不带 `role`、没有挑战应答；带 `hash`+`t` 的旧链路（`wss://zcode.z.ai/ws`、`auth_challenge`/`auth_response`）只剩不带 `app_version` 时下发的 `latest` 版网页端在用，桌面端 4.2 已无此代码。**线上网页端按链接里的 `app_version` 分版本**：桌面端 4.2 的二维码 / 「复制链接」带 `app_version=4.2.0`，加载的是 `/remote/v4/4.2.0/`——账号链路的终端参考实现（`AUTH_FAILED` = 设备不属于当前账号，服务端配对时校验归属；`pair_status_query` 不带 `device_sid`；`client_ts` 用秒；BigModel 走 `/api/v1/oauth/token`，Z.ai / Z.ai (CN) 走 `/api/v1/oauth/cli/init|callback|poll`）。**分析网页端必须看链接实际加载的那一份**（2026-12-10 曾只看 `latest` 就断言「4.2 的二维码扫开网页走不通」，用户贴出实际链接才纠正）。App 目前没有「Z.ai (CN)」（`zai_cn`）这一档账号体系与对应的登录流程，桌面端用 Z.ai (CN) 登录的用户登不进同一个账号。桌面端 bundle 里的 `strictObject` 是**设备角色**自己发包前的校验，不能拿来改终端的帧（曾据此误删 `pair_status_query` 的 `device_sid`）。握手阶段的 `error` 帧与 `pair_status=waiting` 由 `lib/core/relay/relay_auth_error.dart` 归类（`RelayAuthException` = 立即停手，不进重连）。
- 业务操作全部走 WS + RPC。REST 仅用于账号、设备列表与签发 token（`zcode_account_api.dart`）；不要假设 `ZcodeApiClient` 的其余 REST 端点可用。
- 桌面 Host 必须在线；APP 用独立 device_sid，否则会踢掉桌面端。
- `tool/session*.json`、`tool/captures/` 含真实凭据，已 gitignore，**严禁提交**。

## UI 规矩（写任何 UI 前读 `docs/ui-style-guide.md`）

1. 禁止内联魔法数——用 `AppSpacing`/`AppRadius`/`AppTextSizes`/`AppTouch`（`lib/shared/theme/app_design_tokens.dart`）。
2. 动画只动 `transform`/`opacity`；时长用 `AppDur`，曲线用 `AppEase`，禁止裸 `Curves.ease`。
3. 状态色走 `AppColors` + `*Container` 变体，禁止内联 hex。

**git 纪律（2026-12-08 更新）**：上游 `by-yitong/zcode-app` 是别人的仓库——**绝不向 `origin` 推送**，通用改动只走 PR。用户已授权把 iOS 版公开在 fork `huiyi9420/zcode-app` 的 `ios` 分支（默认分支）：发布、改简介、修构建问题时可直接 commit 并 `git push fork ios`；与发布无关的功能改动仍先留工作区，等用户要求再提交。提交信息用中文（`feat:/fix:/chore:` 前缀 + 破折号要点，对齐原仓库 git log 风格）。
