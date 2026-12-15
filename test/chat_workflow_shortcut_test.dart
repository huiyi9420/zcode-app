import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/core/relay/workflow_runs.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/features/chat/widgets/composer_status.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const path = '/workflow-fixture';
const chat = ChatRef(
  taskId: 'fixture',
  workspacePath: path,
  workspaceIdentity: path,
);

class _Relay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
}

class _Chat extends ChatNotifier {
  _Chat()
    : super(
        _Relay(),
        const ChatRef(workspacePath: path, workspaceIdentity: path),
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      );

  void changeWorkflow(String status) {
    state = state.copyWith(
      workflowRuns: WorkflowRuns(
        runs: {
          'fixture-run': WorkflowRun({
            'runId': 'fixture-run',
            'status': status,
            'label': '测试工作流',
            'actors': [
              {
                'siteId': 'review',
                'ordinal': 1,
                'sessionId': 'attached-child',
                'name': '流程内审核员',
              },
            ],
          }),
        },
      ),
    );
  }

  void extraWork(bool active) {
    state = state.copyWith(
      subagents: V4Subagents.fromJson({
        'running': active
            ? [
                {
                  'childSessionId': 'attached-child',
                  'subagentType': '流程内审核员',
                  'status': 'running',
                },
                {
                  'childSessionId': 'independent-child',
                  'subagentType': '独立检查员',
                  'status': 'running',
                },
              ]
            : [],
      }),
      backgroundWorks: active
          ? [
              V4BackgroundWork(
                workId: 'terminal-fixture',
                title: '测试终端',
                startedAt: DateTime.utc(2026),
              ),
            ]
          : [],
    );
  }

  @override
  Future<({List<V4Row> rows, bool hasMore, int? logEpoch})>
  fetchWorkflowActorTranscript(String sessionId, {int? beforeRowId}) async => (
    rows: [V4UserInputRow(rowId: 1, text: '子代理测试正文')],
    hasMore: false,
    logEpoch: 1,
  );

  @override
  Future<Map<String, dynamic>> fetchWorkflowJournal({
    String? runId,
    int? afterSequence,
  }) async => const {'runs': []};
}

void main() {
  testWidgets(
    'bottom workflow shortcut appears only during a run; history stays in More',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final notifier = _Chat();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [chatProvider(chat).overrideWith((_) => notifier)],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: const ChatScreen(workspaceKey: path, taskId: 'fixture'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = find.byType(ComposerStatusBar);
      final workflow = find.descendant(
        of: bar,
        matching: find.byTooltip('查看活跃任务'),
      );
      expect(workflow, findsNothing);
      expect(tester.getSize(bar).height, 0);

      notifier.changeWorkflow('pending');
      await tester.pumpAndSettle();
      expect(workflow, findsNothing);

      notifier.changeWorkflow('running');
      await tester.pumpAndSettle();
      expect(workflow, findsOneWidget);
      expect(find.text('活跃中 1'), findsOneWidget);
      notifier.extraWork(true);
      await tester.pumpAndSettle();
      expect(find.text('活跃中 3'), findsOneWidget);
      expect(find.text('活跃中 4'), findsNothing);
      await tester.tap(workflow);
      await tester.pumpAndSettle();
      expect(find.text('活跃任务'), findsOneWidget);
      expect(find.text('独立检查员'), findsOneWidget);
      expect(find.text('测试终端'), findsOneWidget);
      expect(find.text('流程内审核员'), findsNothing);
      await tester.tap(find.text('独立检查员'));
      await tester.pumpAndSettle();
      expect(find.text('子代理测试正文'), findsOneWidget);
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试工作流'));
      await tester.pumpAndSettle();
      expect(find.text('工作流详情'), findsOneWidget);
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
      expect(find.text('活跃任务'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭工具面板'));
      await tester.pumpAndSettle();
      expect(find.text('活跃任务'), findsNothing);

      notifier.extraWork(false);
      notifier.changeWorkflow('completed');
      await tester.pumpAndSettle();
      expect(workflow, findsNothing);
      expect(tester.getSize(bar).height, 0);

      await tester.tap(find.byTooltip('更多').last);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsWidgets);
      await tester.tap(find.text('工作流与历史'));
      await tester.pumpAndSettle();
      expect(find.text('当前会话的工作流'), findsOneWidget);
      expect(find.text('测试工作流'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);
      await tester.tap(find.text('测试工作流'));
      await tester.pumpAndSettle();
      expect(find.text('工作流详情'), findsOneWidget);
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
      expect(find.text('当前会话的工作流'), findsOneWidget);
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
      expect(find.text('当前会话的工作流'), findsNothing);
      await tester.tap(find.text('用量详情'));
      await tester.pumpAndSettle();
      expect(find.text('本会话 Token'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭工具面板'));
      await tester.pumpAndSettle();
      expect(find.text('本会话 Token'), findsNothing);
      expect(find.text('更多'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
