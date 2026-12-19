import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/background_bash_output.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/core/relay/workflow_runs.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/features/chat/widgets/composer_status.dart';
import 'package:zcode_app/providers/chat_provider.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/core/relay/file_api.dart';
import 'package:zcode_app/providers/file_tree_provider.dart';
import 'package:zcode_app/providers/git_provider.dart';
import 'file_tree_provider_test.dart' show FakeFileApi, FakeGitApi;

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

  final outputsRequested = <String>[];
  @override
  Future<BackgroundBashOutput> loadBackgroundBashOutput(String workId) async {
    outputsRequested.add(workId);
    return const BackgroundBashOutput(
      BashOutputState.ready,
      text: 'fixture output',
      truncated: true,
    );
  }

  final reviewTargets = <(int, String)>[];

  void seedReview() {
    state = state.copyWith(
      messages: [
        DisplayMessage(
          id: 'old',
          role: 'assistant',
          content: '较早答复',
          fileChanges: V4TurnFileChanges(files: 2),
          fileChangesTarget: (rowId: 11, entityId: 'old-turn'),
        ),
        DisplayMessage(
          id: 'new',
          role: 'assistant',
          content: '最近答复',
          fileChanges: V4TurnFileChanges(files: 3),
          fileChangesTarget: (rowId: 29, entityId: 'new-turn'),
        ),
        DisplayMessage(
          id: 'missing',
          role: 'assistant',
          content: '缺定位答复',
          fileChanges: V4TurnFileChanges(files: 9),
        ),
      ],
    );
  }

  @override
  Future<Map<String, dynamic>> fetchFileChanges({
    required int targetRowId,
    required String targetEntityId,
  }) async {
    reviewTargets.add((targetRowId, targetEntityId));
    return const {'files': []};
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
    'running task opens bounded read-only output and returns to activity',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final vm = _Chat()..extraWork(true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [chatProvider(chat).overrideWith((_) => vm)],
          child: const MaterialApp(
            home: ChatScreen(workspaceKey: path, taskId: 'fixture'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('活跃中'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('测试终端'));
      await tester.tap(find.text('测试终端'));
      await tester.pumpAndSettle();
      expect(find.text('后台任务输出'), findsOneWidget);
      expect(find.text('fixture output'), findsOneWidget);
      expect(find.textContaining('内容已截断'), findsOneWidget);
      expect(find.text('只读 · 不发送命令'), findsOneWidget);
      await tester.tap(find.byTooltip('刷新输出'));
      await tester.pumpAndSettle();
      expect(vm.outputsRequested, ['terminal-fixture', 'terminal-fixture']);
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
      expect(find.text('活动'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'More → workspace tools → selected turn review uses nested Back and Close',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final vm = _Chat()..seedReview();
      final files = FakeFileApi(
        dirs: {
          path: const [
            FileEntry(
              name: 'docs',
              path: '$path/docs',
              type: 'directory',
              isSymbolicLink: false,
            ),
            FileEntry(
              name: 'README.md',
              path: '$path/README.md',
              type: 'file',
              isSymbolicLink: false,
            ),
          ],
          '$path/docs': const [
            FileEntry(
              name: 'guide.md',
              path: '$path/docs/guide.md',
              type: 'file',
              isSymbolicLink: false,
            ),
          ],
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatProvider(chat).overrideWith((_) => vm),
            fileApiProvider.overrideWith((_) => files),
            gitApiProvider.overrideWith((_) => FakeGitApi()),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: const ChatScreen(workspaceKey: path, taskId: 'fixture'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('工作区工具'));
      await tester.pumpAndSettle();
      expect(find.text('文件树与搜索'), findsOneWidget);
      expect(find.text('Git 变更'), findsOneWidget);
      expect(find.text('工作流与历史'), findsOneWidget);
      await tester.tap(find.text('文件树与搜索'));
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, '搜索已加载文件');
      await tester.enterText(field, 'docs/guide.md');
      await tester.pumpAndSettle();
      expect(files.reloaded, [path], reason: '搜索不读取未展开目录');
      expect(find.textContaining('只搜索已加载的文件和目录'), findsOneWidget);
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      await tester.tap(find.text('docs'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'docs/guide.md');
      await tester.pumpAndSettle();
      expect(find.text('guide.md'), findsOneWidget);
      expect(find.text('README.md'), findsNothing);
      expect(files.reloaded, [path, '$path/docs']);
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('会话改动审查'));
      await tester.pumpAndSettle();
      expect(find.textContaining('仅列出当前已加载'), findsOneWidget);
      expect(find.textContaining('9 个文件 ·'), findsNothing);
      await tester.tap(find.text('更早一轮 · 2'));
      await tester.pumpAndSettle();
      expect(vm.reviewTargets, [(11, 'old-turn')]);
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
      expect(find.text('会话改动审查'), findsOneWidget);
      await tester.tap(find.text('最近有改动的一轮'));
      await tester.pumpAndSettle();
      expect(vm.reviewTargets, [(11, 'old-turn'), (29, 'new-turn')]);
      await tester.tap(find.byTooltip('关闭工具面板'));
      await tester.pumpAndSettle();
      expect(find.text('会话改动审查'), findsNothing);
      expect(find.byTooltip('更多'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'server delta promotes recent outcome; history is opt-in and live wins',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final vm = _Chat();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatProvider(chat).overrideWith((_) => vm),
            composerShortcutsProvider.overrideWith(
              (_) => {
                ...defaultComposerShortcuts,
                ComposerShortcut.activityHistory,
              },
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: const ChatScreen(workspaceKey: path, taskId: 'fixture'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('活动历史'), findsOneWidget);
      V4Frame frame(V4FramePayload payload, int seq) => V4Frame(
        topic: 'conversation/fixture',
        subscriptionId: 's',
        fromSeq: seq,
        toSeq: seq,
        sentAt: DateTime.utc(2026),
        payload: payload,
      );
      vm.debugHandleFrameForTest(
        frame(
          V4SnapshotPayload(
            V4ConversationSnapshot(
              sessionId: 'fixture',
              logEpoch: 'one',
              seq: 1,
              rows: V4Rows(),
              config: V4Config(),
              control: V4Control(phase: 'draft'),
              meta: V4Meta(),
              workflowRuns: WorkflowRuns(
                runs: {
                  'run': const WorkflowRun({
                    'runId': 'run',
                    'status': 'running',
                    'title': '跑测试',
                  }),
                  'old': const WorkflowRun({
                    'runId': 'old',
                    'status': 'completed',
                  }),
                },
              ),
            ),
          ),
          1,
        ),
      );
      await tester.pump();
      expect(find.text('活跃中 1'), findsOneWidget);
      final finished = V4WorkflowDelta({
        'op': 'workflowRun.updated',
        'runId': 'run',
        'revision': 2,
        'run': {'runId': 'run', 'status': 'errored', 'error': '失败提示'},
      });
      vm.debugHandleFrameForTest(frame(V4DeltasPayload([finished]), 2));
      await tester.pump();
      expect(find.text('已结束 1'), findsOneWidget);
      expect(
        vm.state.recentActivityResults.single.outcome,
        ActivityOutcome.failed,
      );
      await tester.tap(find.text('已结束 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('失败提示'), findsOneWidget);
      await tester.tap(find.text('收起摘要'));
      await tester.pumpAndSettle();
      expect(vm.state.recentActivityResults, isEmpty);
      vm.debugHandleFrameForTest(frame(V4DeltasPayload([finished]), 2));
      await tester.pump(const Duration(milliseconds: 150));
      expect(vm.state.recentActivityResults, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  test(
    'backend disappearance and resultPending are not successful completion',
    () {
      final vm = _Chat();
      addTearDown(vm.dispose);
      var seq = 0;
      void feed(V4FramePayload payload) => vm.debugHandleFrameForTest(
        V4Frame(
          topic: 'conversation/fixture',
          subscriptionId: 's',
          fromSeq: ++seq,
          toSeq: seq,
          sentAt: DateTime.utc(2026),
          payload: payload,
        ),
      );
      V4BackgroundWork work(String status) => V4BackgroundWork(
        workId: 'terminal',
        status: status,
        startedAt: DateTime.utc(2026),
      );
      feed(
        V4SnapshotPayload(
          V4ConversationSnapshot(
            sessionId: 'fixture',
            logEpoch: 'one',
            seq: 1,
            rows: V4Rows(),
            config: V4Config(),
            control: V4Control(phase: 'draft'),
            meta: V4Meta(),
            backgroundWorks: [work('running')],
          ),
        ),
      );
      void patch(String? status) => feed(
        V4DeltasPayload([
          V4StateUpdated({
            'backgroundWorks': [
              if (status != null)
                {'workId': 'terminal', 'kind': 'bash', 'status': status},
            ],
          }),
        ]),
      );
      patch('resultPending');
      patch(null);
      expect(vm.state.recentActivityResults, isEmpty);
      patch('running');
      patch('cancelled');
      expect(
        vm.state.recentActivityResults.single.outcome,
        ActivityOutcome.stopped,
      );
    },
  );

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
      expect(find.text('活动'), findsOneWidget);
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
      expect(find.text('活动'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭工具面板'));
      await tester.pumpAndSettle();
      expect(find.text('活动'), findsNothing);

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
