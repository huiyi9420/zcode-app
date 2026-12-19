import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/features/chat/widgets/message_bubble.dart';
import 'package:zcode_app/features/files/services/ios_file_preview.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/providers/chat_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'fresh local preferences are collapsed and allow up to five MB',
    () async {
      SharedPreferences.setMockInitialValues({});
      var prefs = await SharedPreferences.getInstance();
      expect(autoExpandExecutionFromPrefs(prefs), isFalse);
      expect(playfulWorkHintsFromPrefs(prefs), isFalse);
      expect(sourcePreviewUnitsFromPrefs(prefs), 4);
      expect(sourcePreviewLimitLabel(20), '5 MB');
      await prefs.setBool(kAutoExpandExecutionPrefKey, true);
      await prefs.setBool(kPlayfulWorkHintsPrefKey, true);
      await prefs.setInt(kSourcePreviewLimitPrefKey, 42);
      SharedPreferences.resetStatic();
      prefs = await SharedPreferences.getInstance();
      expect(autoExpandExecutionFromPrefs(prefs), isTrue);
      expect(playfulWorkHintsFromPrefs(prefs), isTrue);
      expect(sourcePreviewUnitsFromPrefs(prefs), 20);
    },
  );

  test('read five MB of source with bounded, sequential requests', () async {
    const max = 5 * 1024 * 1024;
    final payload = utf8.encode('${'A' * (max - 2)}龙末尾');
    var received = 0;
    var chunks = 0;
    final result = await readSourcePrefix(
      remotePath: '/test/full.html',
      limit: max,
      isActive: () => true,
      call: (method, args) async {
        if (method == 'stat') return {'size': payload.length};
        final offset = args['offset'] as int;
        final length = args['length'] as int;
        expect(offset, received);
        expect(length, lessThanOrEqualTo(256 * 1024));
        received += length;
        chunks++;
        return payload.sublist(offset, offset + length);
      },
    );
    expect(received, max);
    expect(chunks, 20);
    expect(result.truncated, isTrue);
    expect(result.text.length, max - 2);
    expect(result.text.endsWith('�'), isFalse);
    final pages = paginatePreviewSource('12😀34\n下一行结束', pageSize: 3);
    expect(pages.join(), '12😀34\n下一行结束');
    for (final page in pages) {
      expect(utf8.decode(utf8.encode(page)), page);
    }
  });

  Widget chat({required bool auto, bool running = true}) {
    return MaterialApp(
      home: Scaffold(
        body: MessageBubble(
          message: DisplayMessage(
            id: 'fake',
            role: 'assistant',
            content: '答复片段',
            isStreaming: running,
            parts: [const ThoughtPart('仅用于测试的片段'), const TextPart('答复片段')],
          ),
          autoExpandExecution: auto,
          theme: ThemeData(),
          workspacePath: '/test',
        ),
      ),
    );
  }

  testWidgets(
    'running history is collapsed when setting is off, reply remains visible',
    (tester) async {
      await tester.pumpWidget(chat(auto: false));
      await tester.pump(const Duration(milliseconds: 280));
      expect(find.text('工作中'), findsOneWidget);
      expect(find.text('思考过程'), findsNothing);
      expect(find.text('仅用于测试的片段'), findsNothing);
      await tester.tap(find.text('工作中'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.text('思考过程'), findsOneWidget);
      expect(find.text('仅用于测试的片段'), findsNothing);
    },
  );

  testWidgets(
    'opt-in expands actual thinking text only during an active turn',
    (tester) async {
      await tester.pumpWidget(chat(auto: true));
      await tester.pump(const Duration(milliseconds: 280));
      expect(find.text('仅用于测试的片段'), findsOneWidget);
      await tester.pumpWidget(chat(auto: true, running: false));
      await tester.pumpAndSettle();
      expect(find.text('仅用于测试的片段'), findsNothing);
    },
  );
}
