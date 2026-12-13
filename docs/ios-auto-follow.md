# iOS 自动跟进 Android 正式版

目标：共享代码跟上 by-yitong/zcode-app 的正式发布，iOS 保留自己的发布版本号。仅运行未签名构建，不把个人 Apple 证书、设备凭据或 GitHub PAT 放进构建任务。

## 试运行与发布

- iOS 构建工作流手动运行时只上传测试产物。一个 `ios-v<版本>` 标签必须与 `pubspec.yaml` 版本完全一致；构建成功后上传 IPA、TIPA、SHA256SUMS 并创建草稿。
- 手动运行 **Follow upstream Android for iOS** 只验证新上游候选，成功后在本次运行的 Artifacts 中下载；即使自动开关已开启，也不会推送 `ios`、创建标签或写入 Release。上游版本无变化时不生成候选，不能拿这种空跑当构建演练。测试用公开 Beta 应走单独的预发布流程。
- 首次应在干净 GitHub Mac runner 完成安装包构建，在 iPhone/iPad 验证升级保留数据、配对/切网、文件与灵动岛，再启用定期跟进。普通提交不发版。
- 同步工作流应只选上游稳定 Release（不选草稿、预发布或不断移动的 main），记录上游 tag **以及提交 SHA**。同一基线不重复发版，标签被重写时停住。
- 基于当前 iOS 分支非破坏性三方合并。上游的 Android 发版工作流、截图及抓包记录不进入 iOS 自动同步；iOS 版本号与项目文件只允许由本仓库规则更新。出现未解决冲突或上游试图改本仓库发版工具时，不更新正式分支。冲突文件列在 Actions 日志中；因为合并未成功，不会推送带冲突的候选分支。
- 候选提交在只有 `contents: read` 的 Mac job 上跑共享测试、打包、验包；发布用另一个 job，仅下载候选与包，不执行候选仓库代码。重新核对 iOS 分支 HEAD，避免覆盖并发提交，再更新分支、打 iOS 标签和发布。不能依赖 `GITHUB_TOKEN` 推标签之后触发另一条工作流；发布应由同一工作流执行或显式调用可复用工作流。
- 并发串行。新 iOS 号从当前已发布和分支版本判断并独立递增。正式发行版不能覆盖；失败重跑应恢复同一候选而不是再加一次版本。如果分支和标签更新成功但建 Release、上传或公开失败，在原运行选 **Re-run failed jobs**。发布 job 仅接受仍指向同一已验收提交的分支和标签；补传草稿缺失的文件，下载并逐字节核对三个资产，再按开关决定是否公开。不覆盖已有文件。下次定时检查发现该版本未完成会报错，不会跳过它发新版本。如果原运行产物过期或分支/标签已变动，停止自动恢复并人工核对，不改标签、不提高版本号。

保留：iPad 布局、ActivityKit/灵动岛、Bundle ID 和 Widgets 扩展、iOS 构建入口。Android 专属悬浮窗和 APK 检查不在 iOS 启用。

## 开启开关

候选分支合入默认分支后，先手动运行 **Build iOS unsigned package**。
试运行安装通过后，在仓库 Settings → Secrets and variables → Actions → Variables
建立 `IOS_AUTO_FOLLOW=true`。仅默认分支 `ios` 上的定时任务能晋级已验证候选；每天检查一次上游，设为 false 即停。
缺省只生成 Release 草稿；确认要直接公开时再设 `IOS_PUBLIC_RELEASE=true`。
正式分支保护如果禁止 Actions 推送，工作流会失败，不会绕过保护。
