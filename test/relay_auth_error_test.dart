// ws2 握手失败归类单测 — 错误码文案、pair_status 推进决策、连接流程错误归一、
// 失败分类 (握手被拒 = fatal, 不进重连循环)。
//
// 错误码与 pair_status 枚举来源: 桌面端 main bundle 的 WM / pk。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/network/reconnect_policy.dart';
import 'package:zcode_app/core/network/zcode_account_api.dart';
import 'package:zcode_app/core/relay/relay_auth_error.dart';

void main() {
  group('错误码 → 用户文案', () {
    test('桌面端 bundle 的五个错误码都有对应说明', () {
      for (final code in [
        'AUTH_FAILED',
        'WRONG_PARAM',
        'KICKED',
        'INTERNAL',
        'DEVICE_OFFLINE',
      ]) {
        final msg = relayAuthMessageFor(code);
        expect(msg, isNotEmpty, reason: code);
        expect(msg.contains(code), isFalse, reason: '$code 应译成中文原因');
      }
    });

    test('账号不一致 / 桌面端离线 / 被挤下线 文案点明原因与下一步', () {
      expect(relayAuthMessageFor('AUTH_FAILED'), contains('账号不一致'));
      expect(relayAuthMessageFor('DEVICE_OFFLINE'), contains('远程控制'));
      expect(relayAuthMessageFor('KICKED'), contains('挤下线'));
    });

    test('未知错误码保留原码, 不假装认识', () {
      expect(relayAuthMessageFor('SOMETHING_NEW'), contains('SOMETHING_NEW'));
    });

    test('toString 就是用户文案 (界面上不再出现异常类名)', () {
      final e = relayAuthExceptionFor('DEVICE_OFFLINE');
      expect(e.code, 'DEVICE_OFFLINE');
      expect(e.toString(), relayAuthMessageFor('DEVICE_OFFLINE'));
    });
  });

  group('pair_status 推进决策', () {
    test('matched → 认证完成', () {
      expect(decidePairStatus('matched'), PairStatusDecision.matched);
    });

    test('waiting → 保持连接等桌面端上线 (不立即失败)', () {
      expect(decidePairStatus('waiting'), PairStatusDecision.waiting);
    });

    test('缺失 / 未知状态 → 协议不符, 立即失败', () {
      expect(decidePairStatus(null), PairStatusDecision.invalid);
      expect(decidePairStatus('pending'), PairStatusDecision.invalid);
      expect(decidePairStatus(''), PairStatusDecision.invalid);
    });
  });

  group('连接流程错误归一 (asHandshakeFailure)', () {
    test('RelayAuthException 原样返回', () {
      final e = relayAuthExceptionFor('AUTH_FAILED');
      expect(asHandshakeFailure(e), same(e));
    });

    test('认证超时的 TimeoutException → 归一为握手失败; 桌面端未上线本身就是', () {
      expect(asHandshakeFailure(authTimeoutException())?.code, 'TIMEOUT');
      expect(asHandshakeFailure(pairTimeoutException())?.code, 'PAIR_TIMEOUT');
    });

    test('登录过期 (取不到 JWT / 换票 401) → 归一为握手失败', () {
      final r = asHandshakeFailure(
        AccountAuthExpiredException('HTTP 401: x'),
      );
      expect(r?.code, 'AUTH_EXPIRED');
      expect(r?.message, contains('重新登录'));
    });

    test('普通网络错误 / 其它异常不是握手失败', () {
      expect(asHandshakeFailure(Exception('SocketException')), isNull);
      expect(asHandshakeFailure(TimeoutException('Timeout: bootstrap')), isNull);
      expect(asHandshakeFailure('No relay client'), isNull);
      expect(asHandshakeFailure(null), isNull);
    });
  });

  group('失败分类', () {
    test('握手被拒 / 桌面端未上线判 fatal (重连只会得到同一个结果)', () {
      expect(
        classifyRelayFailure(relayAuthExceptionFor('AUTH_FAILED')),
        RelayFailureKind.fatal,
      );
      expect(
        classifyRelayFailure(relayAuthExceptionFor('DEVICE_OFFLINE')),
        RelayFailureKind.fatal,
      );
      expect(
        classifyRelayFailure(pairTimeoutException()),
        RelayFailureKind.fatal,
      );
    });
  });
}
