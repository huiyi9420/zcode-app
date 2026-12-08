import 'package:flutter/material.dart';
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
import 'screens/scanner_screen.dart';

/// 扫码得到、等待连接的桌面端。
///
/// 扫码时还没登录 → 暂存在这里, 账号授权成功后由 AccountLoginScreen 接力;
/// 「这台桌面端不在当前账号下 → 切换账号」同样靠它接力。
final pendingScanTargetProvider = StateProvider<RemotePairingUrl?>((_) => null);

/// 设备选择页顶部的一条提示 (启动握手失败转来时携带原因)
final devicePickerNoticeProvider = StateProvider<String?>((_) => null);

/// 连接前的归属核对结果
enum DeviceOwnership {
  /// 在当前账号名下且在线
  ownedOnline,

  /// 在当前账号名下但离线
  ownedOffline,

  /// 当前账号的设备列表里没有它 → 多半是 App 与桌面端登录的账号不一致。
  /// 只是推断 (上报时机、列表延迟也会这样), 所以仍给「仍然连接」的出路。
  notOwned,

  /// 列表查询失败/超时 → 不阻塞, 放行直连
  unknown,
}

/// 保存会话并进入连接流程 (设备选择页与扫码共用)。
Future<void> connectWithSession(WidgetRef ref, ZcodeSession session) async {
  // 上次的失败提示到此为止: 用户已经在连另一台 (或重试同一台)
  ref.read(devicePickerNoticeProvider.notifier).state = null;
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

/// 归属核对: 扫到的桌面端是否在当前登录账号的设备列表里。
///
/// 列表为空正是「账号不一致」的直接表现 — 在握手之前就把它变成一句明确的提示,
/// 而不是让用户对着含糊的超时去猜。查询本身失败则放行 (unknown)。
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

/// 扫码 → 解析 → (未登录先授权) → 核对归属 → 连接。
Future<void> scanAndConnect(BuildContext context, WidgetRef ref) async {
  final raw = await Navigator.of(context, rootNavigator: true).push<String>(
    MaterialPageRoute(
      builder: (_) => const ScannerScreen(),
      fullscreenDialog: true,
    ),
  );
  if (raw == null || !context.mounted) return;

  final result = parseRemotePairingUrl(raw);
  final target = result.target;
  if (target == null) {
    await _showPairingMessage(
      context,
      title: '无法使用这个二维码',
      body: result.message,
    );
    return;
  }

  final account = await _restoreAccount(ref);
  if (!context.mounted) return;
  if (account == null || account.jwt.isEmpty) {
    // 未登录: 先授权, 登录成功后接力连接扫到的这台
    ref.read(pendingScanTargetProvider.notifier).state = target;
    context.go(AppRoutes.accountLogin);
    return;
  }
  await connectScannedTarget(context, ref, target, account);
}

/// 连接扫码得到的桌面端 (已登录): 核对归属 → 连接。
///
/// AccountLoginScreen 在授权成功、且 [pendingScanTargetProvider] 有值时也调它。
/// [api] 供测试注入设备列表接口。
Future<void> connectScannedTarget(
  BuildContext context,
  WidgetRef ref,
  RemotePairingUrl target,
  ZcodeAccount account, {
  ZcodeAccountApi? api,
}) async {
  final ownership = await checkDeviceOwnership(
    jwt: account.jwt,
    deviceSid: target.deviceSid,
    api: api,
  );
  if (!context.mounted) return;

  switch (ownership) {
    case DeviceOwnership.notOwned:
      await _showPairingMessage(
        context,
        title: '这台桌面端不在当前登录的账号下',
        identity: describeAccount(account).summary,
        body: '当前账号的设备列表里没有这台电脑。'
            '桌面端用哪个账号登录 ZCode, 这里就要登录同一个账号。\n'
            '例如桌面端用 BigModel 登录, 这里就要选 BigModel 并登录同一个账号。\n'
            '确认已经是同一个账号, 也可以仍然连接, 由服务端来判定。',
        confirmLabel: '切换账号',
        onConfirm: () async {
          // 保留扫到的设备: 换账号登录成功后自动接着连
          ref.read(pendingScanTargetProvider.notifier).state = target;
          await switchAccount(ref);
          if (context.mounted) context.go(AppRoutes.accountLogin);
        },
        onTryAnyway: () async {
          // 扫码这条路的用处正是在列表靠不住的时候: 不用一个推断把它堵死。
          // 真不属于这个账号时握手会被服务端拒绝, 启动页会给出原因。
          await connectWithSession(ref, target.toSession());
          if (context.mounted) context.go(AppRoutes.splash);
        },
      );
    case DeviceOwnership.ownedOffline:
      await _showPairingMessage(
        context,
        title: '桌面端当前不在线',
        body: '这台电脑上的 ZCode 没有连上远程服务。\n'
            '请在电脑上打开 ZCode 并开启「远程控制」, 然后再扫一次。',
      );
    case DeviceOwnership.ownedOnline:
    case DeviceOwnership.unknown:
      await connectWithSession(ref, target.toSession());
      if (context.mounted) context.go(AppRoutes.splash);
  }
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
  await switchAccount(ref);
  if (context.mounted) context.go(AppRoutes.accountLogin);
}

Future<ZcodeAccount?> _restoreAccount(WidgetRef ref) async {
  try {
    return await ref.read(authRepositoryProvider).restoreAccount();
  } catch (e) {
    appLog.w('[Pairing] 账号凭据读取失败: $e');
    return null;
  }
}

/// 扫码/连接提示框: 标题 + (可选) 当前登录身份 + 说明 + 一个主操作。
///
/// [onTryAnyway] 存在时多一个「仍然连接」; 返回 true 表示用户点了它。
Future<bool> _showPairingMessage(
  BuildContext context, {
  required String title,
  required String body,
  String? identity,
  String? confirmLabel,
  VoidCallback? onConfirm,
  VoidCallback? onTryAnyway,
}) async {
  final theme = Theme.of(context);
  var tryAnyway = false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (identity != null) ...[
            Text(
              '当前登录：$identity',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          Text(
            body,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ),
      actions: [
        if (onConfirm != null)
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
        FilledButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            onConfirm?.call();
          },
          child: Text(confirmLabel ?? '知道了'),
        ),
        if (onTryAnyway != null)
          TextButton(
            onPressed: () {
              tryAnyway = true;
              Navigator.of(ctx).pop();
            },
            child: const Text('仍然连接'),
          ),
      ],
    ),
  );
  if (tryAnyway) onTryAnyway?.call();
  return tryAnyway;
}
