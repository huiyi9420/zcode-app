import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/zcode_account_api.dart';
import '../../../../core/network/zcode_account_identity.dart';
import '../../../../data/models/zcode_session.dart';
import '../../../../shared/theme/app_design_tokens.dart';
import '../../../../shared/theme/app_router.dart';
import '../../../providers/app_providers.dart';
import '../connect_device.dart';
import '../connect_failure.dart';

/// 设备选择页 (账号登录后, design §3)
///
/// listDevices 拉取当前账号名下的桌面端 → 点选 → 组装 accountJwt 会话 →
/// 走 splash (连 relay + 加载工作区)。
///
/// 设备列表按账号隔离。桌面端与 App 的 userId 同取换票响应的 user.user_id,
/// 设备记录也不会因为停止远程控制被删 —— 所以列表为空基本就是两边登录的
/// 不是同一个账号。页首常驻「当前登录的是谁」, 空状态把事实、原因和出路
/// (扫码 / 粘贴链接 / 改用另一个账号体系) 直接摆出来。
class DevicePickerScreen extends ConsumerStatefulWidget {
  const DevicePickerScreen({super.key, this.api});

  /// 账号 API — 仅供测试注入拦截器打桩设备列表; 生产不传, 走默认构造。
  final ZcodeAccountApi? api;

  @override
  ConsumerState<DevicePickerScreen> createState() =>
      _DevicePickerScreenState();

  // ── 纯逻辑 (静态, 供单测; 不触网) ────────────────────────

  /// 设备 → 账号链路会话映射 (design §3)
  ///
  /// mid 缺席为空串 (isValid=false, UI 侧禁点)。
  static ZcodeSession sessionFromDevice(RemoteDevice device) {
    return ZcodeSession(
      mid: device.deviceMid ?? '',
      deviceSid: device.deviceSid,
      deviceName: deviceNameOf(device),
      appVersion: appVersionOf(device),
    );
  }

  /// 会话 deviceName: meta.name 优先, 缺席回退 mobile-browser
  static String deviceNameOf(RemoteDevice device) {
    final name = device.meta?['name'];
    return name is String && name.isNotEmpty ? name : 'mobile-browser';
  }

  /// 对端桌面端版本: meta.version 优先, 缺省 3.16.2 (契约缺省值)
  static String appVersionOf(RemoteDevice device) {
    final v = device.meta?['version'];
    return v is String && v.isNotEmpty ? v : '3.16.2';
  }

  /// mid 尾号 (展示用, 无 mid → '—')
  static String midSuffix(String? mid) {
    if (mid == null || mid.isEmpty) return '—';
    return mid.length <= 6 ? mid : mid.substring(mid.length - 6);
  }

  /// 空状态里「服务器怎么答的」那一行: 正常形状只报台数, 形状异常要如实说
  static String emptyListFact(DeviceListResult list) {
    if (list.shapeUnexpected) {
      return '服务器返回的数据形状与预期不符'
          '（data=${list.dataKind}），已按 0 台处理。';
    }
    if (list.hasDroppedRecords) {
      return '服务器返回了 ${list.rawCount} 条记录，但没有一条是能识别的设备'
          '（已按 0 台处理）。';
    }
    return '服务器返回 0 台设备。';
  }
}

enum _PickerPhase { loading, ready, empty, error }

class _DevicePickerScreenState extends ConsumerState<DevicePickerScreen>
    with WidgetsBindingObserver {
  static const _pollInterval = Duration(seconds: 4);

  ZcodeAccountApi? _defaultApi;
  ZcodeAccountApi get _api =>
      widget.api ?? (_defaultApi ??= ZcodeAccountApi());

  DeviceListResult _list = const DeviceListResult(
    devices: [],
    httpStatus: null,
    code: null,
    dataKind: 'list',
    rawCount: 0,
  );
  List<RemoteDevice> get _devices => _list.devices;

  _PickerPhase _phase = _PickerPhase.loading;
  String? _error;

  /// JWT 过期 (401) → 引导重新登录而非重试
  bool _authExpired = false;

  /// 正在拉列表 (静默刷新时不转圈; 期间不叠加新的拉取)
  bool _loading = false;

  /// 上次连接设备的 sid (进页回填, 列表项标「上次使用」)
  String? _lastDeviceSid;

  /// 正在连接的设备 sid (防重复点击)
  String? _connectingSid;

  /// 当前登录账号的可读描述 (页首常驻: 设备列表按账号隔离, 要让用户看得出登录的是谁)
  AccountIdentity? _identity;

  /// 当前登录凭据 — 只用来在诊断信息里写一句「有效 / 已过期」, 不外泄
  String? _jwt;

  /// 列表为空时的自动刷新
  Timer? _pollTimer;

  /// 本 App 版本 (诊断信息用; 取不到就是「未知」)
  String _appVersion = '未知';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      _readAppVersion();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 去电脑上打开「移动端远程控制」再切回来: 立即刷新一次
    if (state == AppLifecycleState.resumed &&
        (_phase == _PickerPhase.empty || _phase == _PickerPhase.ready)) {
      _load(quiet: true);
    }
  }

  Future<void> _readAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _appVersion = info.version);
    } catch (e) {
      // 取不到版本不影响任何功能, 诊断信息里写「未知」
      appLog.d('[DevicePicker] 读取版本失败: $e');
    }
  }

  /// 拉设备列表。[quiet] 为 true 时不切到转圈 (自动刷新 / 下拉 / 回到前台)。
  Future<void> _load({bool quiet = false}) async {
    if (!mounted || _loading || _connectingSid != null) return;
    _loading = true;
    _setPolling(false);
    if (!quiet) {
      setState(() {
        _phase = _PickerPhase.loading;
        _error = null;
        _authExpired = false;
      });
    }

    try {
      final account = await ref.read(authRepositoryProvider).restoreAccount();
      if (!mounted) return;
      if (account == null || account.jwt.isEmpty) {
        // 没有账号凭据 → 回账号登录页 (不接力扫码留下的旧目标)
        clearPendingScanTarget(ref);
        context.go(AppRoutes.accountLogin);
        return;
      }
      final identity = describeAccount(account);

      // 上次连接设备 (本地读, 与设备列表并行无依赖, 先取再拉列表)
      final storage = ref.read(secureStorageProvider);
      final lastDevice = await storage.getLastDevice();
      final lastSid = lastDevice?['deviceSid'];

      final list = await _api.listDevicesDetailed(jwtOverride: account.jwt);
      if (!mounted) return;
      setState(() {
        _identity = identity;
        _jwt = account.jwt;
        _lastDeviceSid = lastSid is String && lastSid.isNotEmpty ? lastSid : null;
        _list = list;
        _phase = list.devices.isEmpty ? _PickerPhase.empty : _PickerPhase.ready;
      });
      appLog.i(
        '[DevicePicker] 设备列表加载: ${list.devices.length} 台 '
        '(${list.summary}; 登录身份: ${identity.summary})',
      );
    } on AccountAuthExpiredException {
      if (!mounted) return;
      setState(() {
        _phase = _PickerPhase.error;
        _authExpired = true;
        _error = '登录凭据已失效，重新登录即可';
      });
    } catch (e) {
      if (!mounted) return;
      appLog.w('[DevicePicker] 设备列表加载失败: $e');
      setState(() {
        _phase = _PickerPhase.error;
        _error = '设备列表加载失败: $e';
      });
    } finally {
      _loading = false;
      if (mounted) _syncPolling();
    }
  }

  /// 列表为空时每 4 秒自动拉一次: 桌面端要等用户打开「移动端远程控制」
  /// 才会上报设备, 等用户从电脑边回到手机时列表应该已经自己出来了。
  void _syncPolling() {
    _setPolling(_phase == _PickerPhase.empty);
  }

  void _setPolling(bool enabled) {
    if (enabled && _pollTimer == null) {
      _pollTimer = Timer.periodic(_pollInterval, (_) => _load(quiet: true));
    } else if (!enabled) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  /// 选中设备 → 组装会话 → 走 splash 连接 (与扫码连接共用 connectWithSession)
  Future<void> _onTapDevice(RemoteDevice device) async {
    // ws2 URL 需要 mid, 缺 mid 的设备无法连接
    if ((device.deviceMid ?? '').isEmpty) return;
    if (_connectingSid != null) return;
    setState(() => _connectingSid = device.deviceSid);

    try {
      recordListEvidence(ref, device, _identity);
      final session = DevicePickerScreen.sessionFromDevice(device);
      await connectWithSession(ref, session);
      if (!mounted) return;
      // 走 Splash: 连 relay + 加载工作区 + 直达聊天页
      context.go(AppRoutes.splash);
    } catch (e) {
      appLog.w('[DevicePicker] 会话保存失败: $e');
      if (!mounted) return;
      setState(() => _connectingSid = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('连接失败: $e'), behavior: SnackBarBehavior.floating),
      );
    }
  }

  bool get _busy =>
      _phase == _PickerPhase.loading || _connectingSid != null;

  /// 换到另一个账号体系登录 (列表为空 / 握手判定账号不一致时的出路)
  Future<void> _switchToOtherProvider([String? reason]) async {
    final other = otherProvider(_identity?.oauthProvider);
    final who = _identity?.summary;
    await switchAccountFor(
      context,
      ref,
      reason:
          reason ??
          '当前账号${who == null ? '' : '（$who）'}名下没有桌面端。'
              '电脑端用另一个账号体系登录的话，换那个登录。',
      suggest: other,
    );
  }

  /// 登录过期 → 重新登录 (登录页会把上次的账号体系排在最前)
  Future<void> _relogin() async {
    await switchAccountFor(
      context,
      ref,
      reason: '登录已过期，请重新登录。继续用上次的账号体系登录同一个账号即可。',
    );
  }

  Future<void> _copyDiagnostics() async {
    final failure = ref.read(connectFailureProvider);
    final text = buildConnectDiagnostics(
      appVersion: _appVersion,
      identity: _identity,
      credentialState: _jwt == null ? null : describeJwtExpiry(_jwt!),
      list: _phase == _PickerPhase.ready || _phase == _PickerPhase.empty
          ? _list
          : null,
      failure: failure,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('诊断信息已复制，可以粘贴到对话里'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notice = ref.watch(devicePickerNoticeProvider);
    final failure = ref.watch(connectFailureProvider);
    // 上次连接失败后, 已保存的会话还在 → 可以直接重试同一台
    // (会话从安全存储异步恢复, 要 watch 才能在它到位后补出「重试」)
    final canRetry = ref.watch(sessionProvider).valueOrNull?.isValid ?? false;
    final evidence = ref.watch(connectEvidenceProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('选择设备'),
        actions: [
          IconButton(
            icon: const Icon(Icons.content_paste_rounded),
            tooltip: '粘贴链接',
            onPressed: _busy ? null : () => pasteAndConnect(context, ref),
          ),
          IconButton(
            icon: const Icon(Icons.qr_code_scanner_rounded),
            tooltip: '扫码连接',
            onPressed: _busy ? null : () => scanAndConnect(context, ref),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新',
            onPressed: _busy ? null : () => _load(quiet: true),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_identity != null) _accountBanner(theme),
            if (notice != null)
              _noticeBanner(
                theme,
                notice,
                failure,
                canRetry: canRetry,
                evidence: evidence,
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _load(quiet: true),
                child: switch (_phase) {
                  _PickerPhase.loading => const Center(
                    child: CircularProgressIndicator(),
                  ),
                  _PickerPhase.empty => _emptyView(theme, failure),
                  _PickerPhase.error => _statusView(
                    icon: Icons.key_off_rounded,
                    title: _authExpired ? '账号登录已过期' : '加载失败',
                    subtitle: _error ?? '未知错误',
                    action: _authExpired
                        ? FilledButton.icon(
                            onPressed: _relogin,
                            icon: const Icon(Icons.login_rounded, size: 18),
                            label: const Text('重新登录'),
                          )
                        : FilledButton.icon(
                            onPressed: () => _load(),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('重试'),
                          ),
                  ),
                  _PickerPhase.ready => ListView.separated(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    itemCount: _devices.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: AppSpacing.md),
                    itemBuilder: (context, i) => _deviceCard(theme, _devices[i]),
                  ),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 页首: 当前登录的是谁 + 切换账号 (设备列表按账号隔离, 这行必须常驻)
  Widget _accountBanner(ThemeData theme) {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.sm,
        0,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          Icon(
            Icons.account_circle_outlined,
            size: 20,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              '当前登录：${keepIdUnbroken(_identity!.summary)}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          TextButton(
            onPressed: _busy
                ? null
                : () => confirmSwitchAccount(context, ref),
            child: const Text('切换账号'),
          ),
        ],
      ),
    );
  }

  /// 启动握手失败转来时携带的原因 (可关闭) + 对应的出路 (重试 / 改用 X 登录)
  Widget _noticeBanner(
    ThemeData theme,
    String notice,
    ConnectFailure? failure, {
    required bool canRetry,
    ConnectEvidence? evidence,
  }) {
    // 换过账号仍被拒 (多半二维码刷新了): 重试没有意义, 给「重新扫码」
    final staleTarget = failure?.kind == ConnectFailureKind.staleTarget;
    final showRetry = canRetry && !_busy && !staleTarget;
    // 扫码 / 粘贴发起的连接: 换账号登录后自动回到刚才那台, 不经过设备列表
    final retryTarget = evidence?.pairingTarget;
    final switchTo = failure?.switchProvider == true
        ? failure?.suggestedProvider
        : null;
    // 横幅是 errorContainer 底, 按钮沿用默认的 primary 会看不清
    final onBanner = TextButton.styleFrom(
      foregroundColor: theme.colorScheme.onErrorContainer,
      iconColor: theme.colorScheme.onErrorContainer,
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.sm,
        0,
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.xs,
        AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: theme.colorScheme.onErrorContainer,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '上次连接失败：${keepIdUnbroken(notice)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                    height: 1.5,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                tooltip: '关闭',
                color: theme.colorScheme.onErrorContainer,
                onPressed: () {
                  ref.read(devicePickerNoticeProvider.notifier).state = null;
                  ref.read(connectFailureProvider.notifier).state = null;
                },
              ),
            ],
          ),
          if (showRetry || switchTo != null || staleTarget)
            Wrap(
              spacing: AppSpacing.xs,
              children: [
                if (staleTarget)
                  TextButton.icon(
                    style: onBanner,
                    onPressed: _busy
                        ? null
                        : () => scanAndConnect(context, ref),
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                    label: const Text('重新扫码'),
                  ),
                if (showRetry)
                  TextButton.icon(
                    style: onBanner,
                    onPressed: () => context.go(AppRoutes.splash),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重试'),
                  ),
                if (switchTo != null)
                  TextButton.icon(
                    style: onBanner,
                    onPressed: _busy
                        ? null
                        : () => retryTarget != null
                              ? switchAccountAndRetry(
                                  context,
                                  ref,
                                  failure: failure!,
                                  evidence: evidence,
                                )
                              : switchAccountFor(
                                  context,
                                  ref,
                                  reason: failure!.message,
                                  suggest: switchTo,
                                ),
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: Text('改用 ${providerLabelOf(switchTo.name)} 登录'),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// 空状态: 把事实 (谁登录的 / 服务器返回几台)、原因和出路摆出来
  Widget _emptyView(ThemeData theme, ConnectFailure? failure) {
    final identity = _identity;
    final other = otherProvider(identity?.oauthProvider);
    final fact = DevicePickerScreen.emptyListFact(_list);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.desktop_access_disabled_rounded,
              size: 44,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('当前账号下没有桌面端', style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            Text(
              identity == null
                  ? fact
                  : '当前登录：${keepIdUnbroken(identity.summary)}\n$fact',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '桌面端与这里登录的必须是同一个账号: 电脑端用 BigModel 登录, '
              '这里也要用 BigModel 登录同一个账号。\n'
              '电脑端还要打开「$kDesktopPanelName」才会上报设备, '
              '打开后这里会自动刷新。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            FilledButton.icon(
              onPressed: () => scanAndConnect(context, ref),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
              label: const Text('扫码连接'),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: () => pasteAndConnect(context, ref),
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: const Text('粘贴链接'),
                ),
                TextButton.icon(
                  onPressed: () => _load(quiet: true),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('刷新'),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (other != null)
                  TextButton.icon(
                    onPressed: () => _switchToOtherProvider(),
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: Text('改用 ${providerLabelOf(other.name)} 登录'),
                  ),
                TextButton(
                  onPressed: () => confirmSwitchAccount(context, ref),
                  child: const Text('切换账号'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            TextButton.icon(
              onPressed: _copyDiagnostics,
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('复制诊断信息'),
            ),
          ],
        ),
      ),
    );
  }

  /// 单台设备卡片 (仪表盘卡片风格: 圆角 + 细描边, 复用主题 cardTheme)
  Widget _deviceCard(ThemeData theme, RemoteDevice device) {
    final hasMid = (device.deviceMid ?? '').isNotEmpty;
    final connecting = _connectingSid == device.deviceSid;
    final platform = device.meta?['platform'];
    final platformLabel = platform is String && platform.isNotEmpty
        ? platform
        : '未知平台';

    return Card(
      child: ListTile(
        onTap: hasMid && !connecting ? () => _onTapDevice(device) : null,
        leading: _onlineDot(theme, device.online),
        title: Row(
          children: [
            Flexible(
              child: Text(
                device.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            if (device.deviceSid == _lastDeviceSid) ...[
              const SizedBox(width: AppSpacing.sm),
              _lastUsedBadge(theme),
            ],
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            '$platformLabel · v${DevicePickerScreen.appVersionOf(device)} · '
            'MID 尾号 ${DevicePickerScreen.midSuffix(device.deviceMid)}',
            style: AppText.mono(
              context,
              size: AppTextSizes.monoXs,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        trailing: connecting
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : hasMid
            ? Icon(
                Icons.chevron_right_rounded,
                color: theme.colorScheme.onSurfaceVariant,
              )
            : Tooltip(
                message: '设备缺少 mid, 无法连接',
                child: Icon(
                  Icons.block_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
      ),
    );
  }

  /// 「上次使用」小标签 (primary 电光蓝低透明底 + primary 文字, 非绿/紫/琥珀)
  Widget _lastUsedBadge(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text(
        '上次使用',
        style: TextStyle(
          fontSize: AppTextSizes.caption,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  /// 在线状态点: 主题色 (电光蓝) = 在线; 描边空心 = 离线。
  /// 按任务卡禁用绿色系指示色。
  Widget _onlineDot(ThemeData theme, bool online) {
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: online ? theme.colorScheme.primary : Colors.transparent,
        border: Border.all(
          color: online
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: 2,
        ),
      ),
    );
  }

  Widget _statusView({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 44, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: AppSpacing.lg),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: AppSpacing.xl),
              action,
            ],
            const SizedBox(height: AppSpacing.sm),
            TextButton.icon(
              onPressed: _copyDiagnostics,
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('复制诊断信息'),
            ),
          ],
        ),
      ),
    );
  }
}
