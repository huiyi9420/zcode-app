import 'dart:convert';

import '../../data/models/zcode_account.dart';

/// 登录身份的可读描述 (设备选择页 / 失败提示里显示「当前登录的是谁」)。
///
/// 设备列表为空时, 头号原因是 App 与桌面端登录的不是同一个账号 —
/// 把账号体系和账号名摆出来, 用户才能自己判断该不该换。
class AccountIdentity {
  /// 账号体系名: Z.ai / BigModel
  final String providerLabel;

  /// 昵称 / 用户名 / 邮箱 / 手机号 (都没有时为 null)
  final String? name;

  /// 用户 ID (都没有时为 null)
  final String? id;

  const AccountIdentity({
    required this.providerLabel,
    this.name,
    this.id,
  });

  /// 一行摘要: 「BigModel · 张三 · ID …9017」
  String get summary {
    final buf = StringBuffer(providerLabel);
    if (name != null && name!.isNotEmpty) buf.write(' · $name');
    if (id != null && id!.isNotEmpty) buf.write(' · ID ${maskId(id!)}');
    return buf.toString();
  }
}

/// 旧登录没有记录账号体系时的显示文案
const unknownProviderLabel = '未记录账号体系';

String providerLabelOf(String provider) => switch (provider) {
  'bigmodel' => 'BigModel',
  'zai' => 'Z.ai',
  _ => unknownProviderLabel,
};

/// 由账号凭据推导身份描述。
///
/// 来源优先级: userInfo (OAuth 换票响应的 data.user) → JWT payload 声明。
/// userInfo 的键名各供应商不同 (zai 实测 user_id / name / email / avatar;
/// bigmodel 字段未实测), 故按键名候选表宽松探测。
///
/// 账号体系: 本地记录优先; 旧版本登录没存账号体系时退而看 JWT 的 provider
/// 声明, 都没有就如实显示「未记录」, 不猜成 Z.ai。
AccountIdentity describeAccount(ZcodeAccount account) {
  final info = account.userInfo;
  final claims = jwtClaims(account.jwt);
  final claimedProvider = _firstString(claims, const ['provider']);
  final provider = switch (account.provider) {
    'zai' || 'bigmodel' => account.provider,
    _ => switch (claimedProvider) {
      'zai' || 'bigmodel' => claimedProvider!,
      _ => account.provider,
    },
  };
  final name = _firstString(info, const [
    'name',
    'nickname',
    'nick_name',
    'nickName',
    'username',
    'displayName',
    'display_name',
  ]);
  final contact = _firstString(info, const ['email', 'phone', 'mobile']);
  final id = _firstString(info, const [
    'user_id',
    'userId',
    'id',
    'uid',
  ]) ??
      _firstString(claims, const [
        'userId',
        'user_id',
        'uid',
        'sub',
        'id',
      ]);
  return AccountIdentity(
    providerLabel: providerLabelOf(provider),
    name: _maskContact(name ?? contact),
    id: id,
  );
}

/// JWT payload 声明 (不校验签名, 仅解码; 非法输入返回空表)。
///
/// 只用于读取 userId 这类标识字段 — 绝不把 JWT 本体写进日志或界面。
Map<String, dynamic> jwtClaims(String jwt) {
  final parts = jwt.split('.');
  if (parts.length != 3) return const {};
  try {
    var seg = parts[1];
    seg += '=' * (-seg.length % 4);
    final decoded = utf8.decode(base64Url.decode(seg));
    final json = jsonDecode(decoded);
    return json is Map ? Map<String, dynamic>.from(json) : const {};
  } on Object {
    return const {};
  }
}

String? _firstString(Map<String, dynamic> map, List<String> keys) {
  for (final k in keys) {
    final v = map[k];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    if (v is num) return v.toString();
  }
  return null;
}

/// 联系方式脱敏: 邮箱保留首字符与域名, 手机号保留前 3 后 4。
String? _maskContact(String? raw) {
  final v = raw?.trim() ?? '';
  if (v.isEmpty) return null;
  if (v.contains('@')) {
    final at = v.indexOf('@');
    final local = v.substring(0, at);
    if (local.length <= 2) return v;
    return '${local.substring(0, 2)}***${v.substring(at)}';
  }
  if (RegExp(r'^\+?\d{7,}$').hasMatch(v)) {
    final digits = v.replaceFirst(RegExp(r'^\+'), '');
    final tail = v.substring(v.length - 4);
    final head = digits.substring(0, 3);
    return '$head****$tail';
  }
  return v;
}

/// 用户 ID 只露尾号 (完整 ID 较长, 且属于半敏感标识)
String maskId(String id) => id.length <= 6 ? id : '…${id.substring(id.length - 6)}';
