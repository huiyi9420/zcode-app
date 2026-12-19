import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/features/settings/screens/settings_screen.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('About launches the correct $platform repository', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'ZCode',
        packageName: 'ai.zcode.zcodeapp',
        version: '1.2.8',
        buildNumber: '12815',
        buildSignature: '',
      );
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final launched = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') {
          launched.add(call.arguments['url'] as String);
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(platform: platform),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final github = find.text('GitHub');
      await tester.scrollUntilVisible(
        github,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(github);
      await tester.pumpAndSettle();
      expect(github.hitTestable(), findsOneWidget);
      await tester.tap(github);
      await tester.pumpAndSettle();
      if (platform == TargetPlatform.iOS) {
        final feedback = find.text('问题反馈');
        await tester.scrollUntilVisible(
          feedback,
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(feedback);
        await tester.pumpAndSettle();
        expect(feedback.hitTestable(), findsOneWidget);
        await tester.tap(feedback);
        await tester.pumpAndSettle();
        expect(launched, [
          'https://github.com/huiyi9420/zcode-app',
          'https://github.com/huiyi9420/zcode-app/issues',
        ]);
      } else {
        expect(find.text('问题反馈'), findsNothing);
        expect(launched, ['https://github.com/by-yitong/zcode-app']);
      }
    });
  }
}
