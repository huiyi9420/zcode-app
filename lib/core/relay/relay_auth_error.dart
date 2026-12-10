import 'dart:async' show TimeoutException;

import '../network/zcode_account_api.dart';

/// ws2 握手/配对阶段被服务端明确拒绝, 或配对状态异常。
///
/// 携带服务端错误码 (桌面端 4.x bundle 的 WM 枚举) 与面向用户的中文说明。
/// 上层据此立即停手并给出原因 — 这类失败重试只会得到同一个结果。
class RelayAuthException implements Exception {
  /// 服务端错误码: AUTH_FAILED / DEVICE_OFFLINE / KICKED / WRONG_PARAM / INTERNAL;
  /// 或本端生成的 PAIR_<状态> / PAIR_TIMEOUT。
  final String code;

  /// 面向用户的中文说明 (toString 直接返回它, 错误文案不再带异常类名)
  final String message;

  const RelayAuthException(this.code, this.message);

  @override
  String toString() => message;
}

/// 服务端 error 帧错误码 → 用户可读原因 (纯函数, 供单测)。
///
/// 枚举来源: 桌面端 main 进程 bundle 的 WM = ["AUTH_FAILED","WRONG_PARAM",
/// "KICKED","INTERNAL","DEVICE_OFFLINE"]。
String relayAuthMessageFor(String code) {
  switch (code) {
    case 'AUTH_FAILED':
      return '认证失败: App 与桌面端登录的账号不一致, 或这台桌面端已被移除。'
          '请在桌面端重新打开「移动端远程控制」, 并确认两边是同一个账号';
    case 'DEVICE_OFFLINE':
      return '桌面端不在线: 请在电脑上的 ZCode 桌面端打开「移动端远程控制」';
    case 'KICKED':
      return '被其他终端挤下线: 同一台桌面端同时只允许一个手机页面, '
          '请关闭其它手机页面或网页端后重试';
    case 'WRONG_PARAM':
      return '连接参数被服务端拒绝: 请把 App 和桌面端都更新到最新版本';
    case 'INTERNAL':
      return '服务端内部错误, 请稍后重试';
    default:
      return '连接被服务端拒绝 ($code)';
  }
}

RelayAuthException relayAuthExceptionFor(String code) =>
    RelayAuthException(code, relayAuthMessageFor(code));

/// 已连上服务器但桌面端始终未上线 (auth_ack 一直 waiting 直到超时)。
///
/// 做成 RelayAuthException 而不是 TimeoutException: 这不是网络慢, 是配对没成,
/// 应与「被服务端拒绝」同样立即停手。
RelayAuthException pairTimeoutException() => const RelayAuthException(
  'PAIR_TIMEOUT',
  '已连上服务器, 但桌面端没有上线: 请在电脑上打开 ZCode 并开启「移动端远程控制」',
);

/// 认证等待超时 (服务端对 auth_init 既不回 ack 也不回 error)。
///
/// 命名沿用 'Auth timeout' — classifyRelayFailure 靠它判定为鉴权类失败。
TimeoutException authTimeoutException() =>
    TimeoutException('Auth timeout: 服务器没有响应认证请求');

/// 把连接流程里冒出来的错误归一成握手失败; 不是握手失败返回 null。
///
/// 工作区加载把 connect() 的异常存进 AsyncValue.error 而不抛出, 启动页/
/// 首页兜底从状态里取出错误后用这个函数判断: 是握手失败就显示原因并引导
/// 去选择设备, 而不是笼统的「暂无可用工作区」。
RelayAuthException? asHandshakeFailure(Object? error) {
  if (error is RelayAuthException) return error;
  // 取不到 JWT / JWT 已失效 (换短时票时 401): 同样要引导重新登录
  if (error is AccountAuthExpiredException) {
    return const RelayAuthException('AUTH_EXPIRED', '登录已过期, 请重新登录');
  }
  if (error is TimeoutException &&
      (error.message?.contains('Auth timeout') ?? false)) {
    return RelayAuthException('TIMEOUT', error.message ?? '认证超时');
  }
  return null;
}

/// auth_ack / pair_status_ack 的 pair_status → 认证等待如何推进 (纯函数, 供单测)。
///
/// 桌面端 bundle 的 pk 枚举只有 "waiting" | "matched":
/// - matched: 配对成功, 认证完成;
/// - waiting: 桌面端此刻不在线, 保持连接等它上线 (超时由调用方兜底);
/// - 其它/缺失: 协议不符, 立即失败。
enum PairStatusDecision { matched, waiting, invalid }

PairStatusDecision decidePairStatus(String? pairStatus) {
  switch (pairStatus) {
    case 'matched':
      return PairStatusDecision.matched;
    case 'waiting':
      return PairStatusDecision.waiting;
    default:
      return PairStatusDecision.invalid;
  }
}
