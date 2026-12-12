import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zcode_app/features/auth/screens/login_screen.dart';

void main() {
  testWidgets('登录入口同时提供扫码、账号和粘贴链接', (tester) async {
    final router = GoRouter(
      initialLocation: '/login',
      routes: [
        GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
        GoRoute(
          path: '/account-login',
          builder: (_, _) => const Text('选择账号体系'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pumpAndSettle();
    expect(find.text('扫码关联桌面端'), findsOneWidget);
    expect(find.text('无法扫码？粘贴桌面端复制的链接'), findsOneWidget);
    await tester.tap(find.text('账号登录'));
    await tester.pumpAndSettle();
    expect(find.text('选择账号体系'), findsOneWidget);
  });
}
