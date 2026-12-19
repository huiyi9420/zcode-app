import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/workflow_report_access.dart';
import 'package:zcode_app/core/relay/workflow_runs.dart';
import 'package:zcode_app/core/relay/workspace_file_search.dart';
import 'package:zcode_app/features/chat/widgets/workflow_directory.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const chat = ChatRef(workspacePath: '/synthetic', workspaceIdentity: 'fixture');
const run = WorkflowRun({'runId': 'completed-run', 'status': 'completed'});
const route = WorkspaceSearchSelection(
  rootPath: '/synthetic',
  identity: 'fixture',
  hostId: 'fixture-host',
  generation: 1,
);
const reportTitle = '合成 HTML 报告';
const catalogue = {
  'artifacts': [
    {
      'id': 'report-id',
      'kind': 'file',
      'title': reportTitle,
      'version': 2,
      'versions': [
        {
          'version': 1,
          'contentType': 'text/html',
          'sourcePath': '/not-used/changed.html',
        },
        {'version': 2, 'contentType': 'text/html'},
      ],
    },
  ],
};

class _Relay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
}

class _Temp extends PathProviderPlatform {
  _Temp(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Chat extends ChatNotifier {
  _Chat()
    : super(
        _Relay(),
        chat,
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      );
  final methods = <String>[];
  final argsSeen = <Map<String, Object>>[];
  WorkspaceSearchSelection? current = route;

  @override
  Future<Map<String, dynamic>> fetchWorkflowJournal({
    String? runId,
    int? afterSequence,
  }) async => runId == null
      ? {
          'runs': [run.data],
        }
      : {'events': []};

  @override
  WorkflowReportAccess? openWorkflowReports(String runId) {
    if (current == null || runId != run.id) return null;
    return WorkflowReportAccess(
      sessionId: 'parent-session',
      runId: runId,
      route: route,
      confirmedRoute: () => current,
      call: (channel, method, args) async {
        expect(channel, 'zcode-agent');
        methods.add(method);
        final arg = args.single;
        argsSeen.add(arg);
        if (method == 'conversationWorkflowRunArtifactsV4') return catalogue;
        final content = utf8.encode('<p>已发布的版本 ${arg['version']}</p>');
        return {
          'dataBase64': base64Encode(content),
          'mediaType': 'text/html',
          'totalBytes': content.length,
          'nextOffset': null,
        };
      },
    );
  }
}

Future<void> _openHistory(WidgetTester tester, _Chat notifier) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [chatProvider(chat).overrideWith((_) => notifier)],
      child: const MaterialApp(
        home: Scaffold(body: WorkflowDirectory(chat: chat)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('工作流').last);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text('工作流报告'),
    100,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.tap(find.text('工作流报告'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'iOS workflow history reads and previews an explicitly pinned revision',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('workflow-report-test-');
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Temp(temp.path);
      addTearDown(() {
        PathProviderPlatform.instance = previous;
        temp.deleteSync(recursive: true);
      });

      final captured = <(String, String)>[];
      const preview = MethodChannel('zcode/file_preview');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(preview, (call) async {
        final file = File((call.arguments as Map)['path'] as String);
        captured.add((call.method, file.readAsStringSync()));
        return call.method == 'openHtml' ? 'source' : 'closed';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(preview, null));

      final notifier = _Chat();
      await _openHistory(tester, notifier);
      expect(find.text('版本 1'), findsOneWidget);
      await tester.tap(find.text('版本 1'));
      await tester.pumpAndSettle();
      expect(find.text('已发布版本 1'), findsOneWidget);
      expect(notifier.methods, [
        'conversationWorkflowRunArtifactsV4',
        'conversationWorkflowRunArtifactReadV4',
      ]);
      expect(notifier.argsSeen.last, {
        'workspacePath': '/synthetic',
        'workspaceIdentity': 'fixture',
        'sessionId': 'parent-session',
        'runId': 'completed-run',
        'artifactId': 'report-id',
        'version': 1,
        'offset': 0,
        'limit': 131072,
      });
      await tester.runAsync(() async {
        await tester.tap(find.text('预览网页'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('<p>已发布的版本 1</p>'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('分享原报告'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(captured, [
        ('openHtml', '<p>已发布的版本 1</p>'),
        ('shareFile', '<p>已发布的版本 1</p>'),
      ]);
      expect(temp.listSync(), isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'without a confirmed route the report entry never issues RPC',
    (tester) async {
      final notifier = _Chat()..current = null;
      await _openHistory(tester, notifier);
      expect(find.text('当前无法读取报告，请确认桌面连接后重试。'), findsOneWidget);
      expect(notifier.methods, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
