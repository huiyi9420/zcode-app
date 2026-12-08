# ZCode App · iOS 分支

> 基于 [by-yitong/zcode-app](https://github.com/by-yitong/zcode-app) 的 **iOS 适配分支**
>
> 上游是 Android 项目，本分支补齐 iOS 平台并跟进桌面端 4.2 的账号认证协议。

## 这个分支做了什么

### iOS 平台支持（上游没有）

| 能力 | 说明 |
|---|---|
| iOS 工程 | 完整 `ios/` target，deployment target **16.1**，widget extension |
| 灵动岛 Live Activities | 前后台双模：前台 App 内包抱环（上下文/套餐能量条），后台系统岛接管；锁屏实况横幅显示任务名与流式输出 |
| 机型自适应 | 按机型标识解析岛几何（iPhone 18 Pro 系 94.67pt vs 14Pro~17 的 125.33pt） |
| iPad 适配 | 岛能量环按窗口尺寸门控，宽屏布局不拉伸 |
| 平台门控 | `flutter_overlay_window` 等 Android-only 插件在 iOS 安全降级 |
| 打包脚本 | `tool/build_tipa.sh` → 产出版本化未签名 `.tipa`（TrollStore/越狱安装） |

### 桌面端 4.2 协议适配（跨平台可用，已单独提 PR 给上游）

桌面端 4.2 把远程控制从「扫码 URL + hash HMAC」改成**账号 OAuth + ws2**。本分支已迁移：

- `wss://host/api/v1/remote/ws2?token=&mid=`（短时 terminal token，无 HMAC）
- 账号 JWT 作为 `/api/v1/remote/*` 的 Bearer 凭据
- 握手：`auth_init{device_sid, meta, client_ts}`，心跳 `pair_status_query`

### 连接稳定性（本分支额外改进）

- 指数退避 + 抖动（含 pow 溢出防护，attempt=200 回归测试）
- 鉴权类失败立即停手，不进入无限重试
- 网络恢复 / Wi-Fi↔蜂窝切换立即重连（清空退避）

## 安装（未签名，TrollStore / 越狱）

```bash
tool/build_tipa.sh        # 产出 dist/zcode-<版本>.tipa
```

把 `.tipa` 传到设备用 TrollStore 打开安装。桌面名固定 `ZCode`、Bundle ID 固定
`ai.zcode.zcodeapp`（覆盖安装，保留登录态）。需要 entitlements 时用 ldid 注入。

## 首次使用

桌面端 4.2 起需要账号认证：

1. App 登录页 → **账号登录** → 内嵌浏览器登录智谱账号
2. **设备选择** → 选你那台已开远程的桌面端
3. 进入聊天页

旧的「粘贴连接地址 / 扫码」入口已在 4.2 停用（服务端不再接受 hash 凭据）。

## 构建

```bash
flutter pub get
flutter analyze
flutter test
```

Flutter 版本以 `.metadata` 锁定为准（当前 3.44.2 / Dart 3.12）。iOS 构建需要
Xcode + CocoaPods；`third_party/file_picker` 与其传递依赖已 vendored，避免直连
GitHub 拉取失败。

## 许可

继承上游 [MIT License](./LICENSE)。ZCode、智谱 AI、GLM 等名称版权归各自所有方；
本项目与官方无关联，协议实现均为独立逆向研究成果。
