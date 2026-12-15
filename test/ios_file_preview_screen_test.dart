import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/rpc_codec.dart';
import 'package:zcode_app/features/chat/screens/file_preview_screen.dart';
import 'package:zcode_app/features/files/services/ios_file_preview.dart';
import 'package:zcode_app/providers/app_providers.dart';

class _FileRelay extends Fake implements RelayClient {
  @override
  Future<RpcFrame> rpcCall(String channel, String method, dynamic args) async {
    expect(channel, 'file');
    // Simulate an older host: original-file RPC is unavailable, but
    // complete small HTML can still be rendered through the text fallback.
    if (method != 'readTextFile') throw UnsupportedError(method);
    return const RpcFrame(
      typeCode: RpcCodec.typeOk,
      body: {'content': '<h1>预览样本</h1>'},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(iosFilePreviewChannel, (call) async {
      calls.add(call);
      return 'source';
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(iosFilePreviewChannel, null);
  });

  Future<void> open(
    WidgetTester tester,
    TargetPlatform platform, {
    int? line,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [relayClientProvider.overrideWithValue(_FileRelay())],
          child: MaterialApp(
            home: FilePreviewScreen(path: '/work/report.html', line: line),
          ),
        ),
      );
      // Native-preview setup uses real temporary-directory I/O.
      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 8)),
        );
      }
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets('iOS 路径点击默认调用网页预览，选择源码后回原文件页面', (tester) async {
    await open(tester, TargetPlatform.iOS);
    final preview = calls.where((call) => call.method == 'openHtml').single;
    expect(preview.arguments, {'html': '<h1>预览样本</h1>'});
    expect(find.byTooltip('预览网页'), findsOneWidget);
  });

  testWidgets('带代码行号的 HTML 链接保留源码定位', (tester) async {
    await open(tester, TargetPlatform.iOS, line: 2);
    expect(calls, isEmpty);
    expect(find.byTooltip('预览网页'), findsOneWidget);
  });

  testWidgets('Android 保留原有源码预览', (tester) async {
    await open(tester, TargetPlatform.android);
    expect(calls, isEmpty);
    expect(find.byTooltip('预览网页'), findsNothing);
    expect(find.text('report.html'), findsOneWidget);
  });
}
