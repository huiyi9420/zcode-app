import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logging/app_logger.dart';
import '../../core/network/remote_pairing_url.dart';
import '../../core/network/zcode_account_api.dart';
import '../../core/network/zcode_account_identity.dart';
import '../../data/models/zcode_account.dart';
import '../../data/models/zcode_session.dart';
import '../../providers/app_providers.dart';
import '../../shared/theme/app_design_tokens.dart';
import '../../shared/theme/app_router.dart';
import 'connect_failure.dart';
import 'screens/scanner_screen.dart';

export 'connect_failure.dart' show DeviceOwnership;

/// 扫码 / 粘贴链接得到、等待连接的桌面端。
///
/// 还没登录 → 暂存在这里, 账号授权成功后由 AccountLoginScreen 接力;
/// 「换账号登录后自动接着连」同样靠它接力。
final pendingScanTargetProvider = StateProvider<RemotePairingUrl?>((_) => null);

/// 上面那台桌面端是扫码得到的还是粘贴链接得到的 (登录接力时沿用来源)
final pendingPairingSourceProvider = StateProvider<ConnectSource>(
  (_) => ConnectSource.scan,
);

/// 设备选择页顶部的一条提示 (启动握手失败转来时携带原因)
final devicePickerNoticeProvider = StateProvider<String?>((_) => null);

/// 当前这次连接的旁证 (连的是谁 / 当时登录的是谁 / 设备列表怎么看它)
final connectEvidenceProvider = StateProvider<ConnectEvidence?>((_) => null);

/// 最近一次握手失败的定性 (设备选择页据此给出「重试」「改用 X 登录」)
final connectFailureProvider = StateProvider<ConnectFailure?>((_) => null);

/// 账号登录页的提示: 上一次为什么没连上, 先试哪个账号体系
final loginHintProvider = StateProvider<LoginHint?>((_) => null);

/// 待接力的那台桌面端是「换了账号体系之后自动再试」的 (见 [switchAccountAndRetry])。
/// 登录页接力时读一次就清。
final relayAfterProviderSwitchProvider = StateProvider<bool>((_) => false);

/// 保存会话并进入连接流程 (设备选择页与扫码 / 粘贴链接共用)。
Future<void> connectWithSession(WidgetRef ref, ZcodeSession session) async {
  // 上次的失败提示到此为止: 用户已经在连另一台 (或重试同一台)
  ref.read(devicePickerNoticeProvider.notifier).state = null;
  ref.read(connectFailureProvider.notifier).state = null;
  await ref.read(authRepositoryProvider).saveSession(session);
  // 记住上次设备 (设备选择页标「上次使用」)
  await ref.read(secureStorageProvider).saveLastDevice({
    'deviceSid': session.deviceSid,
    'deviceMid': session.mid,
    'deviceName': session.deviceName,
    'appVersion': session.appVersion,
  });
  await ref.read(sessionProvider.notifier).loginWithSession(session);
}

/// 清除账号凭据与会话 (换账号体系 / 换账号)。调用方随后跳账号登录页。
Future<void> switchAccount(WidgetRef ref) async {
  final repo = ref.read(authRepositoryProvider);
  await repo.clearAccount();
  await ref.read(sessionProvider.notifier).logout();
}

/// 放弃「扫码后待接力」的桌面端。
///
/// 待接力的目标平时只在登录成功、接力连接时清掉。用户中途关掉登录页,
/// 或者从首页重新发起「账号登录」时必须清: 否则旧目标会劫持之后的登录
/// (登录成功后被直接连走, 跳过设备选择页)。
void clearPendingScanTarget(WidgetRef ref) {
  ref.read(pendingScanTargetProvider.notifier).state = null;
  ref.read(relayAfterProviderSwitchProvider.notifier).state = false;
}

/// 换账号体系 / 重新登录: 清除登录, 带着 [reason] 跳账号登录页。
///
/// [suggest] 是登录页排在最前的账号体系: 传 `null` (默认) 沿用上次的体系,
/// 传另一个体系则是「改用 X 登录」。
Future<void> switchAccountFor(
  BuildContext context,
  WidgetRef ref, {
  required String reason,
  OAuthProvider? suggest,
}) async {
  OAuthProvider? previous;
  try {
    final account = await ref.read(authRepositoryProvider).restoreAccount();
    previous = describeAccount(account!).oauthProvider;
  } catch (e) {
    appLog.w('[Pairing] 账号凭据读取失败, 按未记录账号体系处理: $e');
  }
  if (!context.mounted) return;
  // 换账号后是「登录 → 选设备」, 不接力扫码得到的旧目标
  clearPendingScanTarget(ref);
  ref.read(loginHintProvider.notifier).state = LoginHint(
    reason: reason,
    suggested: suggest ?? previous,
    previous: previous,
  );
  await switchAccount(ref);
  if (context.mounted) context.go(AppRoutes.accountLogin);
}

/// 连不上、定性为账号问题时用: 换账号登录, 登录成功后**自动回到刚才那台桌面端**。
///
/// 只对扫码 / 粘贴链接发起的连接生效 (旁证里带着完整目标): 换完账号直接再试
/// 同一台, 不必经过设备列表。设备列表点选的连接照旧回设备选择页。
Future<void> switchAccountAndRetry(
  BuildContext context,
  WidgetRef ref, {
  required ConnectFailure failure,
  ConnectEvidence? evidence,
}) async {
  final target = evidence?.pairingTarget;
  await switchAccountFor(
    context,
    ref,
    reason: failure.message,
    suggest: failure.suggestedProvider,
  );
  if (target == null || !context.mounted) return;
  // [switchAccountFor] 清掉了旧的待接力目标; 把刚才那台重新登记,
  // 登录成功后由 AccountLoginScreen 接力直连
  ref.read(pendingScanTargetProvider.notifier).state = target;
  ref.read(pendingPairingSourceProvider.notifier).state = evidence!.source;
  ref.read(relayAfterProviderSwitchProvider.notifier).state = true;
}

/// 记下这次连接的旁证 (设备列表点选: 列表本身就是旁证)
void recordListEvidence(
  WidgetRef ref,
  RemoteDevice device,
  AccountIdentity? identity,
) {
  ref.read(connectEvidenceProvider.notifier).state = ConnectEvidence(
    deviceSid: device.deviceSid,
    deviceName: device.displayName,
    ownership: device.online
        ? DeviceOwnership.ownedOnline
        : DeviceOwnership.ownedOffline,
    identity: identity,
    source: ConnectSource.list,
  );
}

/// 归属核对: 目标桌面端是否在当前登录账号的设备列表里。
///
/// 列表里没有它, 基本就是「账号不一致」— 这份证据留着给握手失败时定性用。
/// 查询本身失败则放行 (unknown)。永不抛异常。
Future<DeviceOwnership> checkDeviceOwnership({
  required String jwt,
  required String deviceSid,
  ZcodeAccountApi? api,
}) async {
  try {
    final devices = await (api ?? ZcodeAccountApi())
        .listDevices(jwtOverride: jwt)
        .timeout(const Duration(seconds: 8));
    for (final d in devices) {
      if (d.deviceSid == deviceSid) {
        return d.online ? DeviceOwnership.ownedOnline : DeviceOwnership.ownedOffline;
      }
    }
    return DeviceOwnership.notOwned;
  } catch (e) {
    appLog.w('[Pairing] 设备归属核对失败, 放行直连: $e');
    return DeviceOwnership.unknown;
  }
}

/// 扫码 → 解析 → (未登录先授权) → 直接连接扫到的那一台。
Future<void> scanAndConnect(BuildContext context, WidgetRef ref) async {
  final raw = await Navigator.of(context, rootNavigator: true).push<String>(
    MaterialPageRoute(
      builder: (_) => const ScannerScreen(),
      fullscreenDialog: true,
    ),
  );
  if (raw == null || !context.mounted) return;
  await connectWithPairingText(context, ref, raw);
}

/// 粘贴链接关联: 桌面端「移动端远程控制」面板有「复制链接」, 不方便扫码时用。
Future<void> pasteAndConnect(BuildContext context, WidgetRef ref) async {
  final String? raw;
  try {
    raw = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  } catch (e) {
    appLog.w('[Pairing] 读取剪贴板失败: $e');
    if (!context.mounted) return;
    await _showPairingMessage(
      context,
      title: '读取剪贴板失败',
      body: '请改用扫码, 或检查系统是否允许本 App 读取剪贴板。',
    );
    return;
  }
  if (!context.mounted) return;
  if (raw == null || raw.trim().isEmpty) {
    await _showPairingMessage(
      context,
      title: '剪贴板里没有连接链接',
      body: '在电脑上的 ZCode 打开「$kDesktopPanelName」，点「复制链接」，'
          '再回到这里粘贴。',
    );
    return;
  }
  await connectWithPairingText(context, ref, raw, source: ConnectSource.paste);
}

/// 扫码 / 粘贴链接共用的入口: 解析 → (未登录先授权) → 连接。
Future<void> connectWithPairingText(
  BuildContext context,
  WidgetRef ref,
  String raw, {
  ConnectSource source = ConnectSource.scan,
}) async {
  final result = parseRemotePairingUrl(raw);
  final target = result.target;
  if (target == null) {
    if (!context.mounted) return;
    await _showPairingMessage(
      context,
      title: source == ConnectSource.paste ? '这不是可用的连接链接' : '无法使用这个二维码',
      body: result.message,
    );
    return;
  }

  final account = await _restoreAccount(ref);
  if (!context.mounted) return;
  if (account == null || account.jwt.isEmpty) {
    // 未登录: 先授权, 登录成功后接力连接扫到的这台
    ref.read(pendingScanTargetProvider.notifier).state = target;
    ref.read(pendingPairingSourceProvider.notifier).state = source;
    context.go(AppRoutes.accountLogin);
    return;
  }
  await connectScannedTarget(context, ref, target, account, source: source);
}

/// 登录成功后的接力。
///
/// 扫码 / 粘贴链接后进来登录的 ([pendingScanTargetProvider] 有值) → 连接那一台;
/// 已经进入连接流程就**不能再跳设备选择页** (会覆盖掉去启动页的跳转, 连接根本不会发起)。
/// 没有待接力的目标 → 去设备选择页。返回是否已进入连接流程。
/// [api] 供测试注入设备列表接口。
Future<bool> continueAfterLogin(
  BuildContext context,
  WidgetRef ref,
  ZcodeAccount account, {
  ZcodeAccountApi? api,
}) async {
  final pending = ref.read(pendingScanTargetProvider);
  if (pending != null) {
    ref.read(pendingScanTargetProvider.notifier).state = null;
    final source = ref.read(pendingPairingSourceProvider);
    // 换账号体系后的自动再试: 再被拒就不算账号不一致 (多半二维码刷新了)
    final afterSwitch = ref.read(relayAfterProviderSwitchProvider);
    ref.read(relayAfterProviderSwitchProvider.notifier).state = false;
    final started = await connectScannedTarget(
      context,
      ref,
      pending,
      account,
      api: api,
      source: source,
      afterProviderSwitch: afterSwitch,
    );
    if (started) return true;
    // 核对过程被外部关掉, 没进入连接流程 → 落到设备选择页
    if (!context.mounted) return false;
  }
  // 替换路由: 回退不再回到授权页
  context.go(AppRoutes.devicePicker);
  return false;
}

/// 连接二维码 / 链接指向的那台桌面端 (已登录): 记下旁证 → 直接连接。
///
/// 不再用「不在当前账号名下」的对话框拦人: 设备列表只是旁证, 账号对不对
/// 由握手时的服务端裁决。真的不一致时启动页会把原因和出路带回设备选择页
/// (见 [explainConnectFailure])。
///
/// [continueAfterLogin] 在登录成功、且 [pendingScanTargetProvider] 有值时也调它。
/// 返回是否已进入连接流程 (已跳去启动页)。
/// [api] 供测试注入设备列表接口。
/// [afterProviderSwitch]: 这次是换账号体系后的自动再试 (再被拒就不算账号不一致)。
Future<bool> connectScannedTarget(
  BuildContext context,
  WidgetRef ref,
  RemotePairingUrl target,
  ZcodeAccount account, {
  ZcodeAccountApi? api,
  ConnectSource source = ConnectSource.scan,
  bool afterProviderSwitch = false,
}) async {
  final ownership = await showDialog<DeviceOwnership>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BusyDialog<DeviceOwnership>(
      future: checkDeviceOwnership(
        jwt: account.jwt,
        deviceSid: target.deviceSid,
        api: api,
      ),
      message: target.deviceName.isEmpty
          ? '正在关联桌面端…'
          : '正在关联「${target.deviceName}」…',
    ),
  );
  if (!context.mounted) return false;
  ref.read(connectEvidenceProvider.notifier).state = ConnectEvidence(
    deviceSid: target.deviceSid,
    deviceName: target.deviceName,
    ownership: ownership ?? DeviceOwnership.unknown,
    identity: describeAccount(account),
    source: source,
    pairingTarget: target,
    afterProviderSwitch: afterProviderSwitch,
  );
  await connectWithSession(ref, target.toSession());
  if (!context.mounted) return false;
  context.go(AppRoutes.splash);
  return true;
}

/// 切换账号 (带确认): 清除登录后需要重新授权。
Future<void> confirmSwitchAccount(BuildContext context, WidgetRef ref) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('切换账号?'),
      content: const Text('会清除当前登录, 需要重新授权。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('切换账号'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await switchAccountFor(
    context,
    ref,
    reason: genericReloginFailure.message,
  );
}

Future<ZcodeAccount?> _restoreAccount(WidgetRef ref) async {
  try {
    return await ref.read(authRepositoryProvider).restoreAccount();
  } catch (e) {
    appLog.w('[Pairing] 账号凭据读取失败: $e');
    return null;
  }
}

/// 扫码/粘贴提示框: 标题 + 说明 + 一个「知道了」。
Future<void> _showPairingMessage(
  BuildContext context, {
  required String title,
  required String body,
}) async {
  final theme = Theme.of(context);
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(
        body,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          height: 1.5,
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

/// 等一个有上限的异步结果时挡住界面 (返回值即结果; 被外部关掉时为 null)。
class _BusyDialog<T> extends StatefulWidget {
  final Future<T> future;
  final String message;

  const _BusyDialog({required this.future, required this.message});

  @override
  State<_BusyDialog<T>> createState() => _BusyDialogState<T>();
}

class _BusyDialogState<T> extends State<_BusyDialog<T>> {
  @override
  void initState() {
    super.initState();
    widget.future.then(
      (value) {
        if (mounted) Navigator.of(context, rootNavigator: true).pop(value);
      },
      onError: (Object e) {
        appLog.w('[Pairing] 关联前的核对出错: $e');
        if (mounted) Navigator.of(context, rootNavigator: true).pop(null);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                widget.message,
                style: theme.textTheme.bodyMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
