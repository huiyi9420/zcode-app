import '../../core/network/zcode_account_api.dart';
import '../../core/network/zcode_account_identity.dart';
import '../../core/network/remote_pairing_url.dart';
import '../../core/relay/relay_auth_error.dart';

/// 桌面端那个面板在界面上的名字 (4.2 语言包: webRemoteControl.title)
const kDesktopPanelName = '移动端远程控制';

/// 这次连接是怎么发起的
enum ConnectSource { scan, paste, list, launch }

/// 连接前的归属核对: 目标桌面端在当前登录账号的设备列表里是什么状态
enum DeviceOwnership {
  /// 在当前账号名下且在线
  ownedOnline,

  /// 在当前账号名下但离线
  ownedOffline,

  /// 当前账号的设备列表里没有它。
  ///
  /// 桌面端与 App 的 userId 同取换票响应的 user.user_id, 设备记录也不会因为
  /// 停止远程控制被删 —— 所以列表里没有它, 基本就是两边登录的不是同一个账号。
  notOwned,

  /// 列表查询失败/超时 → 不阻塞, 放行直连
  unknown,
}

/// 一次连接尝试的旁证: 连的是谁、当时登录的是谁、设备列表怎么看它。
///
/// 握手被服务端拒绝或超时时, 单看错误码分不清「账号不一致」和「桌面端没开」
/// (两者的表现可能都是一直 waiting)。把列表证据和握手结果合起来才能说准。
class ConnectEvidence {
  final String deviceSid;
  final String deviceName;
  final DeviceOwnership ownership;
  final AccountIdentity? identity;
  final ConnectSource source;

  /// 扫码 / 粘贴链接得到的完整目标 (设备列表点选时为 null)。
  ///
  /// 握手失败、需要换账号时靠它回到同一台桌面端, 不必再经过设备列表。
  final RemotePairingUrl? pairingTarget;

  /// 这次是「换了账号体系之后自动回到同一台桌面端」的再试。
  ///
  /// 再被拒就不能再归为「账号不一致」(否则会在两个账号体系之间来回切),
  /// 多半是二维码已经刷新。
  final bool afterProviderSwitch;

  const ConnectEvidence({
    required this.deviceSid,
    required this.deviceName,
    required this.ownership,
    required this.identity,
    required this.source,
    this.pairingTarget,
    this.afterProviderSwitch = false,
  });

  /// 换一份列表旁证, 目标与来源原样保留 (启动预判用)
  ConnectEvidence withListEvidence({
    required DeviceOwnership ownership,
    required AccountIdentity? identity,
    String? deviceName,
  }) => ConnectEvidence(
    deviceSid: deviceSid,
    deviceName: deviceName ?? this.deviceName,
    ownership: ownership,
    identity: identity,
    source: source,
    pairingTarget: pairingTarget,
    afterProviderSwitch: afterProviderSwitch,
  );

  /// 同一份旁证, 去掉「换账号后的再试」标记 (连上之后用)
  ConnectEvidence get withoutProviderSwitchFlag => ConnectEvidence(
    deviceSid: deviceSid,
    deviceName: deviceName,
    ownership: ownership,
    identity: identity,
    source: source,
    pairingTarget: pairingTarget,
  );
}

enum ConnectFailureKind {
  /// 两边登录的不是同一个账号 (或很可能不是)
  accountMismatch,

  /// 换过账号体系后仍连不上扫码得到的那台: 多半二维码已刷新
  staleTarget,

  /// 桌面端没有连上远程服务
  desktopOffline,

  /// 登录凭据过期
  loginExpired,

  /// 被其它终端挤下线
  kicked,

  /// 账号没问题, 但认证被拒 (票据/登记失效)
  rejected,

  /// 其它 (参数 / 服务端 / 网络)
  other,
}

/// 握手失败的定性: 给用户看的原因 + 下一步该换什么
class ConnectFailure {
  final ConnectFailureKind kind;
  final String message;

  /// 建议优先尝试的账号体系 (换体系, 或继续用同一体系重新登录)
  final OAuthProvider? suggestedProvider;

  const ConnectFailure({
    required this.kind,
    required this.message,
    this.suggestedProvider,
  });

  /// 界面上要不要给「改用 X 登录」: 只有确定该换到另一个账号体系时
  bool get switchProvider =>
      kind == ConnectFailureKind.accountMismatch && suggestedProvider != null;
}

/// 没有具体定性、只是要换账号登录时的理由
const genericReloginFailure = ConnectFailure(
  kind: ConnectFailureKind.other,
  message: '换一个账号登录。电脑端 ZCode 用哪个账号体系登录, 这里就选同一个。',
);

/// 另一个账号体系 (只有 Z.ai 与 BigModel 两种)
OAuthProvider? otherProvider(OAuthProvider? provider) => switch (provider) {
  OAuthProvider.zai => OAuthProvider.bigmodel,
  OAuthProvider.bigmodel => OAuthProvider.zai,
  null => null,
};

/// 握手失败 + 列表旁证 → 定性 (纯函数, 供单测)。
ConnectFailure explainConnectFailure(
  RelayAuthException handshake, {
  ConnectEvidence? evidence,
}) {
  final identity = evidence?.identity;
  final who = identity?.summary;
  final ownership = evidence?.ownership;

  switch (handshake.code) {
    case 'AUTH_FAILED':
      // 设备就在当前账号名下 → 账号是对的, 被拒的是认证本身
      if (ownership == DeviceOwnership.ownedOnline ||
          ownership == DeviceOwnership.ownedOffline) {
        return const ConnectFailure(
          kind: ConnectFailureKind.rejected,
          message: '账号是对的（这台桌面端就在当前账号的设备列表里），'
              '但服务端拒绝了认证。请在电脑上关闭再重新打开'
              '「移动端远程控制」后点重试；仍然不行就重新登录。',
        );
      }
      // 换过账号体系后又被拒: 不能再归为账号不一致 (会来回切), 多半是二维码刷新了
      if (evidence?.afterProviderSwitch == true) return staleTargetFailure;
      return ConnectFailure(
        kind: ConnectFailureKind.accountMismatch,
        message: who == null
            ? relayAuthMessageFor(handshake.code)
            : '服务端拒绝了连接：当前登录的 $who 不是这台桌面端登录的账号，'
                  '或者二维码已经刷新过。'
                  '改用另一个账号体系登录，或回到首页重新扫码。',
        suggestedProvider: otherProvider(identity?.oauthProvider),
      );
    case 'PAIR_TIMEOUT':
    case 'DEVICE_OFFLINE':
      if (ownership == DeviceOwnership.notOwned && who != null) {
        // 换过账号体系后仍然配不上: 同样不再归为账号不一致
        if (evidence?.afterProviderSwitch == true) return staleTargetFailure;
        return ConnectFailure(
          kind: ConnectFailureKind.accountMismatch,
          message: '已连上服务器，但没有配对成功。当前登录的 $who 名下'
              '没有这台桌面端：多半是电脑端登录的是另一个账号，'
              '也可能是电脑端没开「移动端远程控制」。',
          suggestedProvider: otherProvider(identity?.oauthProvider),
        );
      }
      return desktopOfflineFailure;
    case 'AUTH_EXPIRED':
      return ConnectFailure(
        kind: ConnectFailureKind.loginExpired,
        message: identity == null
            ? '登录已过期，请重新登录。'
            : '登录已过期，请重新登录。'
                  '继续用 ${identity.providerLabel} 登录同一个账号即可。',
        suggestedProvider: identity?.oauthProvider,
      );
    case 'KICKED':
      return const ConnectFailure(
        kind: ConnectFailureKind.kicked,
        message: '被其他终端挤下线：同一台桌面端同一时间只允许一个手机页面。'
            '请关闭其它手机页面或网页端后重试。',
      );
    default:
      return ConnectFailure(
        kind: ConnectFailureKind.other,
        message: relayAuthMessageFor(handshake.code),
      );
  }
}

/// 换过账号体系后仍然连不上扫码 / 粘贴得到的那台: 多半二维码已刷新
const staleTargetFailure = ConnectFailure(
  kind: ConnectFailureKind.staleTarget,
  message: '换了账号后仍然连不上这台桌面端：可能是电脑上的二维码已经刷新，'
      '也可能这次登录的仍不是电脑端的账号。请回到首页重新扫码。',
);

/// 已连上服务器, 但目标桌面端没有上线
const desktopOfflineFailure = ConnectFailure(
  kind: ConnectFailureKind.desktopOffline,
  message: '桌面端当前不在线：请在电脑上打开 ZCode 的「移动端远程控制」，'
      '看到「等待手机连接」后再点重试。',
);

/// 账号登录页的提示: 上一次为什么没连上, 先试哪个账号体系
class LoginHint {
  /// 一句话原因 (登录页顶部显示)
  final String reason;

  /// 建议先试的账号体系 (排在前面)
  final OAuthProvider? suggested;

  /// 上一次用的账号体系 (标「上次使用」)
  final OAuthProvider? previous;

  const LoginHint({required this.reason, this.suggested, this.previous});
}

/// 账号体系卡片的顺序。
///
/// 默认与桌面端登录页一致: BigModel（中国）在前, Z.ai（全球）在后
/// (桌面端 provider 配置 order: bigmodel=0, zai=1)。有建议时把建议的排到最前。
List<OAuthProvider> providerOrder(LoginHint? hint) {
  const base = [OAuthProvider.bigmodel, OAuthProvider.zai];
  final suggested = hint?.suggested;
  if (suggested == null) return base;
  return [suggested, ...base.where((p) => p != suggested)];
}

/// 只给界面显示用: 把「ID …001234」整段粘住, 省略号和数字不被拆到两行。
///
/// 复制出去的诊断文本不要过这一道 —— 里面会多出不换行空格与零宽连接符。
String keepIdUnbroken(String text) => text.replaceAllMapped(
      RegExp(r'ID (\S+)'),
      (m) => 'ID\u00A0${m[1]!.replaceFirst('…', '…\u2060')}',
    );

/// 「复制诊断信息」的文本 (纯函数, 供单测)。
///
/// 只含定位所需的标识尾号, 不含 JWT / 短时票; 联系方式沿用身份描述的脱敏。
String buildConnectDiagnostics({
  required String appVersion,
  AccountIdentity? identity,
  String? credentialState,
  DeviceListResult? list,
  ConnectFailure? failure,
}) {
  final b = StringBuffer();
  b.writeln('ZCode iOS $appVersion');
  b.writeln('账号体系: ${identity?.providerLabel ?? '未登录'}');
  if (identity != null) b.writeln('账号: ${identity.summary}');
  if (credentialState != null) b.writeln('登录凭据: $credentialState');
  if (list != null) {
    b.writeln('设备列表: ${list.summary}');
    for (final d in list.devices) {
      final meta = d.meta ?? const <String, dynamic>{};
      b.writeln(
        '  - ${d.displayName} · ${meta['platform'] ?? '?'} · '
        'v${meta['version'] ?? '?'} · ${d.online ? '在线' : '离线'} · '
        'sid ${maskId(d.deviceSid)} · mid ${maskId(d.deviceMid ?? '—')}',
      );
    }
  }
  if (failure != null) {
    b.writeln('上次连接失败: [${failure.kind.name}] ${failure.message}');
  }
  return b.toString().trimRight();
}
