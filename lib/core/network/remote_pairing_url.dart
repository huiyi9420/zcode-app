import '../../data/models/zcode_session.dart';

/// 桌面端「远程控制」二维码 (或连接地址) 解析结果。
///
/// 桌面端 4.x 的二维码内容 (main bundle 的 buildWebRemoteControlExternalQrUrl):
///   https://zcode.z.ai/remote/v4?sid=<device_sid>&mid=<device_mid>&name=<设备名>&app_version=<版本>
/// — 没有 hash。带 hash 的 v3 二维码属于旧的 HMAC 扫码链路, 服务端已不再接受。
class RemotePairingUrl {
  /// 设备 SID (二维码 sid 参数, 形如 d_xxxx)
  final String deviceSid;

  /// 设备 MID (二维码 mid 参数, ws2 连接 URL 用)
  final String deviceMid;

  /// 桌面端设备名 (可空)
  final String deviceName;

  /// 桌面端版本 (可空)
  final String appVersion;

  const RemotePairingUrl({
    required this.deviceSid,
    required this.deviceMid,
    this.deviceName = '',
    this.appVersion = '',
  });

  /// 转成账号链路的会话 (与设备选择页 sessionFromDevice 同构)。
  /// name / app_version 缺席时用 ZcodeSession 的默认值。
  ZcodeSession toSession() {
    final name = deviceName.trim();
    final version = appVersion.trim();
    return ZcodeSession(
      mid: deviceMid,
      deviceSid: deviceSid,
      deviceName: name.isEmpty ? 'mobile-browser' : name,
      appVersion: version.isEmpty ? '3.16.2' : version,
    );
  }
}

/// 二维码不可用的原因
enum PairingUrlProblem {
  /// 不是 ZCode 桌面端连接二维码
  notZcode,

  /// 旧版桌面端的 v3 + hash 二维码 (HMAC 扫码链路已停用)
  legacyHash,

  /// 是连接二维码但缺 sid / mid
  missingParam,

  /// 内容无法解析
  malformed,
}

/// 解析结果: [target] 与 [problem] 二者必有其一
class PairingUrlResult {
  final RemotePairingUrl? target;
  final PairingUrlProblem? problem;

  const PairingUrlResult._(this.target, this.problem);

  bool get ok => target != null;

  /// 面向用户的原因说明
  String get message =>
      pairingProblemMessage(problem ?? PairingUrlProblem.malformed);
}

/// 各类不可用原因的用户文案
String pairingProblemMessage(PairingUrlProblem problem) {
  switch (problem) {
    case PairingUrlProblem.notZcode:
      return '这不是 ZCode 桌面端的连接二维码, 请扫桌面端「远程控制」里的二维码';
    case PairingUrlProblem.legacyHash:
      return '这是旧版桌面端的二维码 (带 hash 的扫码方式已停用)。'
          '请把桌面端升级到 4.x, 重新打开「远程控制」后再扫';
    case PairingUrlProblem.missingParam:
      return '二维码缺少设备信息 (sid / mid), 请在桌面端重新打开「远程控制」后再扫';
    case PairingUrlProblem.malformed:
      return '无法识别的二维码内容';
  }
}

/// 解析桌面端连接二维码 / 连接地址。
///
/// 域名: zcode.z.ai 或其子域。路径: …/remote/v<N> (v3 不带 hash 与 v4 同形,
/// 桌面端按版本二选一)。sid 兼容 device_sid、mid 兼容 device_mid 两种键名。
PairingUrlResult parseRemotePairingUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return const PairingUrlResult._(null, PairingUrlProblem.malformed);
  }
  Uri uri;
  try {
    uri = Uri.parse(trimmed);
  } on FormatException {
    return const PairingUrlResult._(null, PairingUrlProblem.malformed);
  }
  // 没有 http(s) scheme 的是纯文本/相对路径, 根本不是连接地址
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    return const PairingUrlResult._(null, PairingUrlProblem.malformed);
  }
  final host = uri.host.toLowerCase();
  if (host != 'zcode.z.ai' && !host.endsWith('.zcode.z.ai')) {
    return const PairingUrlResult._(null, PairingUrlProblem.notZcode);
  }
  final segments = uri.pathSegments;
  final remoteIndex = segments.indexOf('remote');
  if (remoteIndex < 0 || remoteIndex + 1 >= segments.length) {
    return const PairingUrlResult._(null, PairingUrlProblem.notZcode);
  }
  final version = segments[remoteIndex + 1];
  if (!RegExp(r'^v\d+$').hasMatch(version)) {
    return const PairingUrlResult._(null, PairingUrlProblem.notZcode);
  }
  final q = uri.queryParameters;
  final hash = q['hash'] ?? '';
  if (hash.isNotEmpty) {
    return const PairingUrlResult._(null, PairingUrlProblem.legacyHash);
  }
  final sid = (q['sid'] ?? q['device_sid'] ?? '').trim();
  final mid = (q['mid'] ?? q['device_mid'] ?? '').trim();
  if (sid.isEmpty || mid.isEmpty) {
    return const PairingUrlResult._(null, PairingUrlProblem.missingParam);
  }
  return PairingUrlResult._(
    RemotePairingUrl(
      deviceSid: sid,
      deviceMid: mid,
      deviceName: (q['name'] ?? '').trim(),
      appVersion: (q['app_version'] ?? '').trim(),
    ),
    null,
  );
}
