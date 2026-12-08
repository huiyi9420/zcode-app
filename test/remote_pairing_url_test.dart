// 桌面端「远程控制」二维码解析单测 — 覆盖 4.x 的 v4 无 hash 形态、v3 无 hash、
// 旧版 v3 + hash、缺参数、非连接码。
//
// 二维码形态来源: 桌面端 main bundle 的 buildWebRemoteControlExternalQrUrl —
//   {baseUrl}/remote/v4?sid=<device_sid>&mid=<device_mid>&name=<设备名>&app_version=<版本>
// 且显式删掉 hash / t 两个旧参数。
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/network/remote_pairing_url.dart';

void main() {
  const sid = 'd_A1b2C3d4E5f6G7h8I9j0K1';
  const mid = 'mid_abc123';
  const v4 =
      'https://zcode.z.ai/remote/v4?sid=$sid&mid=$mid&name=MacBook%20Pro&app_version=4.2.0';

  group('可用二维码', () {
    test('v4 全参数: sid / mid / name / app_version 各就各位', () {
      final r = parseRemotePairingUrl(v4);
      expect(r.ok, isTrue);
      final t = r.target!;
      expect(t.deviceSid, sid);
      expect(t.deviceMid, mid);
      expect(t.deviceName, 'MacBook Pro');
      expect(t.appVersion, '4.2.0');
    });

    test('v4 只有 sid + mid: 会话用 ZcodeSession 默认的设备名与版本', () {
      final t = parseRemotePairingUrl(
        'https://zcode.z.ai/remote/v4?sid=$sid&mid=$mid',
      ).target!;
      final s = t.toSession();
      expect(s.deviceSid, sid);
      expect(s.mid, mid);
      expect(s.deviceName, 'mobile-browser');
      expect(s.appVersion, '3.16.2');
      expect(s.isValid, isTrue);
    });

    test('toSession 与设备选择页的会话映射同构', () {
      final s = parseRemotePairingUrl(v4).target!.toSession();
      expect(s.deviceName, 'MacBook Pro');
      expect(s.appVersion, '4.2.0');
      expect(s.isValid, isTrue);
    });

    test('v3 不带 hash 与 v4 同形 (旧版本桌面端走账号认证时生成)', () {
      final r = parseRemotePairingUrl(
        'https://zcode.z.ai/remote/v3?sid=$sid&mid=$mid',
      );
      expect(r.ok, isTrue);
      expect(r.target!.deviceSid, sid);
    });

    test('路径带语言前缀 /cn/remote/v4 也能解析', () {
      final r = parseRemotePairingUrl(
        'https://zcode.z.ai/cn/remote/v4?sid=$sid&mid=$mid',
      );
      expect(r.ok, isTrue);
    });

    test('zcode.z.ai 的子域名也接受; 首尾空白容忍', () {
      final r = parseRemotePairingUrl(
        '  https://app.zcode.z.ai/remote/v4?sid=$sid&mid=$mid\n',
      );
      expect(r.ok, isTrue);
    });

    test('键名兼容 device_sid / device_mid', () {
      final r = parseRemotePairingUrl(
        'https://zcode.z.ai/remote/v4?device_sid=$sid&device_mid=$mid',
      );
      expect(r.ok, isTrue);
      expect(r.target!.deviceSid, sid);
      expect(r.target!.deviceMid, mid);
    });
  });

  group('不可用二维码 → 给出原因而不是静默忽略', () {
    test('旧版 v3 + hash: HMAC 扫码链路已停用', () {
      final r = parseRemotePairingUrl(
        'https://zcode.z.ai/remote/v3?sid=$sid&hash=abcdef0123456789&mid=$mid',
      );
      expect(r.ok, isFalse);
      expect(r.problem, PairingUrlProblem.legacyHash);
      expect(r.message, contains('升级'));
    });

    test('v4 带 hash 参数同样按旧版处理 (hash 不再被接受)', () {
      final r = parseRemotePairingUrl(
        'https://zcode.z.ai/remote/v4?sid=$sid&mid=$mid&hash=deadbeef',
      );
      expect(r.problem, PairingUrlProblem.legacyHash);
    });

    test('缺 mid → missingParam', () {
      final r = parseRemotePairingUrl(
        'https://zcode.z.ai/remote/v4?sid=$sid',
      );
      expect(r.problem, PairingUrlProblem.missingParam);
    });

    test('缺 sid → missingParam', () {
      final r = parseRemotePairingUrl(
        'https://zcode.z.ai/remote/v4?mid=$mid',
      );
      expect(r.problem, PairingUrlProblem.missingParam);
    });

    test('其它网站的码 → notZcode', () {
      final r = parseRemotePairingUrl('https://example.com/remote/v4?sid=a&mid=b');
      expect(r.problem, PairingUrlProblem.notZcode);
    });

    test('仿冒域名 zcode.z.ai.evil.com → notZcode', () {
      final r = parseRemotePairingUrl(
        'https://zcode.z.ai.evil.com/remote/v4?sid=a&mid=b',
      );
      expect(r.problem, PairingUrlProblem.notZcode);
    });

    test('zcode 域名但不是 /remote/v<N> 路径 → notZcode', () {
      expect(
        parseRemotePairingUrl('https://zcode.z.ai/cn/share/callback?x=1').problem,
        PairingUrlProblem.notZcode,
      );
      expect(
        parseRemotePairingUrl('https://zcode.z.ai/remote').problem,
        PairingUrlProblem.notZcode,
      );
      expect(
        parseRemotePairingUrl('https://zcode.z.ai/remote/vx?sid=a&mid=b').problem,
        PairingUrlProblem.notZcode,
      );
    });

    test('空串 / 非 URL / 纯文本 → malformed', () {
      expect(parseRemotePairingUrl('').problem, PairingUrlProblem.malformed);
      expect(parseRemotePairingUrl('   ').problem, PairingUrlProblem.malformed);
      expect(
        parseRemotePairingUrl('hello world').problem,
        PairingUrlProblem.malformed,
      );
    });

    test('每种原因都有用户文案', () {
      for (final p in PairingUrlProblem.values) {
        expect(pairingProblemMessage(p), isNotEmpty);
      }
    });
  });
}
