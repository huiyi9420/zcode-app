import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('授权页日志只允许固定事件和枚举的供应商名', () {
    final source = File(
      'lib/features/auth/screens/account_login_screen.dart',
    ).readAsStringSync();
    final calls = RegExp(r'appLog\.\w+\s*\(([\s\S]*?)\);')
        .allMatches(source)
        .map((match) => match.group(1)!.trim())
        .toList();
    expect(calls, isNotEmpty);
    final allowed = <String>{
      r"'[AccountLogin] 选定供应商: ${provider.name}'",
      "'[AccountLogin] 授权页加载失败'",
      "'[AccountLogin] 命中授权回调'",
      "'[AccountLogin] 授权回调返回失败'",
      "'[AccountLogin] state nonce 不一致, 拒绝换票'",
      "'[AccountLogin] 开始换票'",
      "'[AccountLogin] OAuth 换票成功'",
      "'[AccountLogin] OAuth 换票失败'",
    };
    expect(calls.toSet(), allowed);
  });
}
