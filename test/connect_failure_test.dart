// 连接失败的定性 (connect_failure.dart) 纯逻辑单测:
// - 握手错误码 + 设备列表旁证 → 原因与下一步 (账号不一致 / 桌面端离线 / 登录过期)
// - 账号体系卡片的顺序与「改用哪个账号体系」
// - 诊断信息文本: 只含尾号, 不含凭据
// - 身份描述: 账号体系标识 + 登录凭据有效期
// 不触网。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/network/zcode_account_api.dart';
import 'package:zcode_app/core/network/zcode_account_identity.dart';
import 'package:zcode_app/core/relay/relay_auth_error.dart';
import 'package:zcode_app/data/models/zcode_account.dart';
import 'package:zcode_app/features/auth/connect_failure.dart';

const _bigmodel = AccountIdentity(
  providerLabel: 'BigModel',
  provider: 'bigmodel',
  name: '阿测',
  id: '70000000000001234',
);

ConnectEvidence _evidence(DeviceOwnership ownership, {AccountIdentity? identity = _bigmodel}) {
  return ConnectEvidence(
    deviceSid: 'd_A1b2C3d4E5f6G7h8I9j0K1',
    deviceName: '示例的 Mac',
    ownership: ownership,
    identity: identity,
    source: ConnectSource.scan,
  );
}

/// 造一个 payload 可控的 JWT (签名段随意, 只解码 payload)
String _jwt(Map<String, Object> claims) {
  String seg(String s) => base64UrlEncode(utf8.encode(s)).replaceAll('=', '');
  return '${seg('{"alg":"none"}')}.${seg(jsonEncode(claims))}.sig';
}

void main() {
  group('explainConnectFailure: 握手错误码 + 列表旁证', () {
    test('AUTH_FAILED 且设备不在账号名下 → 账号不一致, 建议改用另一个账号体系', () {
      final f = explainConnectFailure(
        relayAuthExceptionFor('AUTH_FAILED'),
        evidence: _evidence(DeviceOwnership.notOwned),
      );
      expect(f.kind, ConnectFailureKind.accountMismatch);
      expect(f.message, contains('BigModel · 阿测'));
      expect(f.message, contains('不是这台桌面端登录的账号'));
      expect(f.switchProvider, isTrue);
      expect(f.suggestedProvider, OAuthProvider.zai);
    });

    test('AUTH_FAILED 但设备就在账号名下 → 账号没问题, 是认证被拒 (不给换体系)', () {
      for (final ownership in [DeviceOwnership.ownedOnline, DeviceOwnership.ownedOffline]) {
        final f = explainConnectFailure(
          relayAuthExceptionFor('AUTH_FAILED'),
          evidence: _evidence(ownership),
        );
        expect(f.kind, ConnectFailureKind.rejected);
        expect(f.message, contains('账号是对的'));
        expect(f.switchProvider, isFalse);
      }
    });

    test('一直 waiting 直到超时 + 设备不在账号名下 → 多半是账号不一致, 也可能是没开远程控制', () {
      final f = explainConnectFailure(
        pairTimeoutException(),
        evidence: _evidence(DeviceOwnership.notOwned),
      );
      expect(f.kind, ConnectFailureKind.accountMismatch);
      expect(f.message, contains('没有配对成功'));
      expect(f.message, contains('没有这台桌面端'));
      expect(f.message, contains('移动端远程控制'));
      expect(f.switchProvider, isTrue);
    });

    test('一直 waiting 直到超时 + 设备在账号名下 → 就是桌面端离线', () {
      for (final code in ['PAIR_TIMEOUT', 'DEVICE_OFFLINE']) {
        final f = explainConnectFailure(
          RelayAuthException(code, 'x'),
          evidence: _evidence(DeviceOwnership.ownedOffline),
        );
        expect(f.kind, ConnectFailureKind.desktopOffline);
        expect(f.message, contains('桌面端当前不在线'));
        expect(f.message, contains('等待手机连接'));
        expect(f.switchProvider, isFalse);
      }
    });

    test('列表查询失败 (unknown) 不被当成账号不一致', () {
      final f = explainConnectFailure(
        pairTimeoutException(),
        evidence: _evidence(DeviceOwnership.unknown),
      );
      expect(f.kind, ConnectFailureKind.desktopOffline);
    });

    test('没有旁证 (启动直连): 退回错误码对应的通用文案', () {
      final f = explainConnectFailure(relayAuthExceptionFor('AUTH_FAILED'));
      expect(f.kind, ConnectFailureKind.accountMismatch);
      expect(f.message, relayAuthMessageFor('AUTH_FAILED'));
      expect(f.switchProvider, isFalse);
    });

    test('旧登录没记录账号体系: 说得清「当前登录的是谁」, 但不猜该换成哪个', () {
      const legacy = AccountIdentity(providerLabel: unknownProviderLabel, name: '阿测');
      final f = explainConnectFailure(
        relayAuthExceptionFor('AUTH_FAILED'),
        evidence: _evidence(DeviceOwnership.notOwned, identity: legacy),
      );
      expect(f.message, contains('阿测'));
      expect(f.suggestedProvider, isNull);
      expect(f.switchProvider, isFalse);
    });

    test('登录过期 → 继续用上次的账号体系重新登录', () {
      final f = explainConnectFailure(
        const RelayAuthException('AUTH_EXPIRED', '登录已过期'),
        evidence: _evidence(DeviceOwnership.ownedOnline),
      );
      expect(f.kind, ConnectFailureKind.loginExpired);
      expect(f.message, contains('重新登录'));
      expect(f.message, contains('BigModel'));
      expect(f.suggestedProvider, OAuthProvider.bigmodel);
    });

    test('被挤下线 / 其它错误码 → 原样说明', () {
      final kicked = explainConnectFailure(relayAuthExceptionFor('KICKED'));
      expect(kicked.kind, ConnectFailureKind.kicked);
      expect(kicked.message, contains('挤下线'));
      final other = explainConnectFailure(relayAuthExceptionFor('INTERNAL'));
      expect(other.kind, ConnectFailureKind.other);
      expect(other.message, relayAuthMessageFor('INTERNAL'));
    });
  });

  group('换账号体系后的再试', () {
    const evidence = ConnectEvidence(
      deviceSid: 'd_A1b2C3d4E5f6G7h8I9j0K1',
      deviceName: '示例的 Mac',
      ownership: DeviceOwnership.notOwned,
      identity: AccountIdentity(
        providerLabel: 'BigModel',
        provider: 'bigmodel',
        name: '阿测',
        id: '70000000000001234',
      ),
      source: ConnectSource.scan,
      afterProviderSwitch: true,
    );

    test('换过账号后仍被拒: 不再归为账号不一致 (否则来回切), 提示重新扫码', () {
      final f = explainConnectFailure(
        relayAuthExceptionFor('AUTH_FAILED'),
        evidence: evidence,
      );
      expect(f.kind, ConnectFailureKind.staleTarget);
      expect(f.switchProvider, isFalse);
      expect(f.suggestedProvider, isNull);
      expect(f.message, contains('重新扫码'));
    });

    test('换过账号后仍然等不到配对 (超时 / 离线): 同样提示重新扫码, 不建议换回去', () {
      for (final code in ['PAIR_TIMEOUT', 'DEVICE_OFFLINE']) {
        final f = explainConnectFailure(
          relayAuthExceptionFor(code),
          evidence: evidence,
        );
        expect(f.kind, ConnectFailureKind.staleTarget, reason: code);
        expect(f.switchProvider, isFalse, reason: code);
      }
    });

    test('换过账号后设备就在名下却被拒: 仍是「账号是对的, 认证被拒」', () {
      final f = explainConnectFailure(
        relayAuthExceptionFor('AUTH_FAILED'),
        evidence: const ConnectEvidence(
          deviceSid: 'd_A1b2C3d4E5f6G7h8I9j0K1',
          deviceName: '示例的 Mac',
          ownership: DeviceOwnership.ownedOnline,
          identity: AccountIdentity(providerLabel: 'BigModel', provider: 'bigmodel'),
          source: ConnectSource.scan,
          afterProviderSwitch: true,
        ),
      );
      expect(f.kind, ConnectFailureKind.rejected);
    });

    test('账号不一致的文案同时给出「改用另一个账号体系」与「重新扫码」', () {
      final f = explainConnectFailure(
        relayAuthExceptionFor('AUTH_FAILED'),
        evidence: const ConnectEvidence(
          deviceSid: 'd_A1b2C3d4E5f6G7h8I9j0K1',
          deviceName: '示例的 Mac',
          ownership: DeviceOwnership.notOwned,
          identity: AccountIdentity(
            providerLabel: 'BigModel',
            provider: 'bigmodel',
            name: '阿测',
            id: '70000000000001234',
          ),
          source: ConnectSource.scan,
        ),
      );
      expect(f.message, contains('二维码已经刷新'));
      expect(f.message, contains('重新扫码'));
    });

    test('withListEvidence 只换列表旁证, 目标/来源/再试标记保留; 连上后可去掉标记', () {
      final updated = evidence.withListEvidence(
        ownership: DeviceOwnership.ownedOnline,
        identity: null,
      );
      expect(updated.ownership, DeviceOwnership.ownedOnline);
      expect(updated.afterProviderSwitch, isTrue);
      expect(updated.source, ConnectSource.scan);
      final done = updated.withoutProviderSwitchFlag;
      expect(done.afterProviderSwitch, isFalse);
      expect(done.deviceSid, evidence.deviceSid);
      expect(done.ownership, DeviceOwnership.ownedOnline);
    });
  });

  group('账号体系顺序与建议', () {
    test('默认与桌面端登录页同序: BigModel 在前', () {
      expect(providerOrder(null), [OAuthProvider.bigmodel, OAuthProvider.zai]);
    });

    test('有建议时排到最前, 且不重复', () {
      final order = providerOrder(
        const LoginHint(reason: 'r', suggested: OAuthProvider.zai),
      );
      expect(order, [OAuthProvider.zai, OAuthProvider.bigmodel]);
    });

    test('otherProvider: 两种体系互为另一个, 未知为 null', () {
      expect(otherProvider(OAuthProvider.zai), OAuthProvider.bigmodel);
      expect(otherProvider(OAuthProvider.bigmodel), OAuthProvider.zai);
      expect(otherProvider(null), isNull);
    });
  });

  group('buildConnectDiagnostics', () {
    const list = DeviceListResult(
      devices: [
        RemoteDevice(
          deviceSid: 'd_A1b2C3d4E5f6G7h8I9j0K1',
          deviceMid: 'mid_example_000111',
          online: true,
          meta: {'name': '示例的 Mac', 'platform': 'darwin', 'version': '4.2.0'},
        ),
        RemoteDevice(deviceSid: 'd_short', online: false),
      ],
      httpStatus: 200,
      code: 0,
      dataKind: 'list',
      rawCount: 2,
    );

    test('带版本 / 身份 / 凭据状态 / 设备列表 / 失败原因', () {
      final text = buildConnectDiagnostics(
        appVersion: '9.9.9',
        identity: _bigmodel,
        credentialState: '有效至 2030-01-01 08:00',
        list: list,
        failure: explainConnectFailure(
          relayAuthExceptionFor('AUTH_FAILED'),
          evidence: _evidence(DeviceOwnership.notOwned),
        ),
      );
      expect(text, contains('ZCode iOS 9.9.9'));
      expect(text, contains('账号体系: BigModel'));
      expect(text, contains('账号: BigModel · 阿测 · ID …001234'));
      expect(text, contains('登录凭据: 有效至 2030-01-01 08:00'));
      expect(text, contains('设备列表: HTTP 200 · code=0 · 2 台'));
      expect(text, contains('示例的 Mac · darwin · v4.2.0 · 在线'));
      expect(text, contains('离线'));
      expect(text, contains('上次连接失败: [accountMismatch]'));
    });

    test('标识只露尾号; 不出现完整 sid / mid / 用户 ID', () {
      final text = buildConnectDiagnostics(
        appVersion: '1.0.0',
        identity: _bigmodel,
        list: list,
      );
      expect(text, isNot(contains('d_A1b2C3d4E5f6G7h8I9j0K1')));
      expect(text, isNot(contains('mid_example_000111')));
      expect(text, isNot(contains('70000000000001234')));
      expect(text, contains('…I9j0K1'));
    });

    test('未登录 / 无列表 / 形状异常也能生成', () {
      final bare = buildConnectDiagnostics(appVersion: '1.0.0');
      expect(bare, contains('账号体系: 未登录'));
      expect(bare, isNot(contains('设备列表')));

      const odd = DeviceListResult(
        devices: [],
        httpStatus: 200,
        code: 0,
        dataKind: 'null',
        rawCount: 0,
      );
      expect(odd.shapeUnexpected, isTrue);
      expect(odd.summary, contains('data=null'));

      // 服务器有返回, 但记录不是对象: 「几台」要按服务器说的报, 不能说成 0 台
      const dropped = DeviceListResult(
        devices: [],
        httpStatus: 200,
        code: 0,
        dataKind: 'list',
        rawCount: 2,
      );
      expect(dropped.shapeUnexpected, isFalse);
      expect(dropped.hasDroppedRecords, isTrue);
      expect(dropped.summary, contains('服务器返回 2 条'));
      expect(
        buildConnectDiagnostics(appVersion: '1.0.0', list: odd),
        contains('(data=null)'),
      );
    });
  });

  group('keepIdUnbroken (仅界面显示)', () {
    const summary = 'BigModel · 阿测 · ID …001234';

    test('「ID …尾号」整段粘住: 空格不换行, 省略号后加零宽连接符', () {
      final out = keepIdUnbroken('当前登录：$summary');
      expect(out, contains('ID\u00A0…\u2060001234'));
    });

    test('可见字符不变 (去掉粘合字符后与原文相同)', () {
      const src = '当前登录的 $summary 不是这台桌面端登录的账号。';
      final visible = keepIdUnbroken(src)
          .replaceAll('\u00A0', ' ')
          .replaceAll('\u2060', '');
      expect(visible, src);
    });

    test('没有 ID 的文本原样返回', () {
      const src = '桌面端当前不在线：请在电脑上打开 ZCode 的「移动端远程控制」。';
      expect(keepIdUnbroken(src), src);
    });
  });

  group('AccountIdentity / 登录凭据', () {
    test('describeAccount 带出账号体系标识; 未记录时为 null', () {
      final bm = describeAccount(
        const ZcodeAccount(jwt: 'j', provider: 'bigmodel', userInfo: {'name': '阿测'}),
      );
      expect(bm.oauthProvider, OAuthProvider.bigmodel);
      final legacy = describeAccount(const ZcodeAccount(jwt: 'j', provider: ''));
      expect(legacy.providerLabel, unknownProviderLabel);
      expect(legacy.oauthProvider, isNull);
    });

    test('JWT exp → 过期时间与状态; 缺 exp → 未知', () {
      final jwt = _jwt({'exp': 2000000000});
      expect(jwtExpiry(jwt), DateTime.fromMillisecondsSinceEpoch(2000000000 * 1000, isUtc: true));
      final now = DateTime.fromMillisecondsSinceEpoch(1000000000 * 1000);
      expect(describeJwtExpiry(jwt, now: now), startsWith('有效至'));
      final later = DateTime.fromMillisecondsSinceEpoch(2000000100 * 1000);
      expect(describeJwtExpiry(jwt, now: later), startsWith('已过期'));
      expect(describeJwtExpiry('not-a-jwt'), '未知有效期');
      expect(describeJwtExpiry(_jwt({'sub': 'u'})), '未知有效期');
    });
  });
}
