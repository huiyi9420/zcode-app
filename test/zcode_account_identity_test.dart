// 登录身份描述单测 — 账号体系名、昵称/联系方式提取与脱敏、JWT 声明兜底。
//
// 设备列表按账号隔离; 列表为空的头号原因是 App 与桌面端登录的不是同一个账号,
// 所以界面必须能说出「当前登录的是 BigModel 还是 Z.ai、是哪个账号」。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/network/zcode_account_identity.dart';
import 'package:zcode_app/data/models/zcode_account.dart';

/// 造一个形态合法的 JWT (不校验签名, 只为解码 payload)
String fakeJwt(Map<String, dynamic> claims) {
  String seg(Object v) =>
      base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
  return '${seg({'alg': 'HS256', 'typ': 'JWT'})}.${seg(claims)}.sig';
}

void main() {
  group('账号体系名', () {
    test('bigmodel → BigModel, zai → Z.ai', () {
      expect(providerLabelOf('bigmodel'), 'BigModel');
      expect(providerLabelOf('zai'), 'Z.ai');
    });

    test('未记录 (旧版本登录没存账号体系) → 如实显示, 不冒充 Z.ai', () {
      // 冒充 Z.ai 会把「设备列表为空」的排查方向带偏
      expect(providerLabelOf(''), unknownProviderLabel);
      expect(providerLabelOf('something-else'), unknownProviderLabel);
    });

    test('本地未记录时退而看 JWT 的 provider 声明', () {
      final id = describeAccount(
        ZcodeAccount(jwt: fakeJwt({'provider': 'bigmodel'}), provider: ''),
      );
      expect(id.providerLabel, 'BigModel');
      final none = describeAccount(ZcodeAccount(jwt: fakeJwt({}), provider: ''));
      expect(none.providerLabel, unknownProviderLabel);
    });
  });

  group('昵称 / 用户 ID 提取', () {
    test('zai 实测字段: user_id / name', () {
      final id = describeAccount(
        ZcodeAccount(
          jwt: fakeJwt({}),
          provider: 'zai',
          userInfo: {'user_id': '70000000000001234', 'name': '阿测'},
        ),
      );
      expect(id.providerLabel, 'Z.ai');
      expect(id.name, '阿测');
      expect(id.id, '70000000000001234');
      expect(id.summary, 'Z.ai · 阿测 · ID …001234');
    });

    test('bigmodel: nickname / userId 键名变体', () {
      final id = describeAccount(
        ZcodeAccount(
          jwt: fakeJwt({}),
          provider: 'bigmodel',
          userInfo: {'nickname': '阿路', 'userId': 10086},
        ),
      );
      expect(id.providerLabel, 'BigModel');
      expect(id.name, '阿路');
      expect(id.id, '10086'); // 数值型 ID 转字符串
    });

    test('没有昵称时用邮箱 (脱敏) 作名称', () {
      final id = describeAccount(
        ZcodeAccount(
          jwt: fakeJwt({}),
          userInfo: {'email': 'someone@example.com'},
        ),
      );
      expect(id.name, 'so***@example.com');
    });

    test('没有昵称和邮箱时用手机号 (脱敏) 作名称', () {
      final id = describeAccount(
        ZcodeAccount(jwt: fakeJwt({}), userInfo: {'phone': '13812345678'}),
      );
      expect(id.name, '138****5678');
    });

    test('userInfo 为空时从 JWT 声明兜底取用户 ID', () {
      final id = describeAccount(
        ZcodeAccount(jwt: fakeJwt({'userId': 'u_42', 'exp': 1})),
      );
      expect(id.id, 'u_42');
      expect(id.name, isNull);
      expect(id.summary, 'Z.ai · ID u_42');
    });

    test('什么都没有: 只剩账号体系名', () {
      final id = describeAccount(const ZcodeAccount(jwt: 'not-a-jwt'));
      expect(id.summary, 'Z.ai');
      expect(id.name, isNull);
      expect(id.id, isNull);
    });
  });

  group('JWT 声明解码', () {
    test('合法 JWT 解出 payload', () {
      final claims = jwtClaims(fakeJwt({'sub': 's1', 'userId': 'u1'}));
      expect(claims['sub'], 's1');
      expect(claims['userId'], 'u1');
    });

    test('非法输入返回空表而不抛出', () {
      expect(jwtClaims(''), isEmpty);
      expect(jwtClaims('a.b'), isEmpty);
      expect(jwtClaims('a.!!!.c'), isEmpty);
    });
  });

  group('ID 尾号', () {
    test('长 ID 只露后 6 位, 短 ID 原样', () {
      expect(maskId('70000000000001234'), '…001234');
      expect(maskId('12345'), '12345');
      expect(maskId('123456'), '123456');
    });
  });
}
