import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/core/relay/workflow_runs.dart';
import 'package:zcode_app/features/chat/widgets/chat_floating_header.dart';
import 'package:zcode_app/features/chat/widgets/workflow_directory.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const chat = ChatRef(workspacePath: '/fixture');
const live = {
  'runId': 'live',
  'label': '仅用于测试的工作流',
  'status': 'running',
  'currentPhase': '评审阶段',
  'phaseNames': ['设计阶段', '评审阶段'],
  'usage': {'nodesUnlisted': 2, 'nodesUnlistedSettled': 1},
  'actors': [
    {
      'siteId': 'actor',
      'ordinal': 1,
      'name': '评审员',
      'status': 'running',
      'sessionId': 'child-live',
    },
  ],
  'nodes': [
    {'siteId': 'node', 'ordinal': 1, 'phase': 'queued', 'phaseName': '评审阶段'},
  ],
};
const oldRun = {'runId': 'old', 'label': '旧工作流（无模板）', 'status': 'completed'};

class FixtureChat extends ChatNotifier {
  FixtureChat()
    : super(
        FixtureRelay(),
        chat,
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      ) {
    state = const ChatState(
      workflowRuns: WorkflowRuns(runs: {'live': WorkflowRun(live)}),
    );
  }

  final requests = <(String, int?)>[];

  @override
  Future<({List<V4Row> rows, bool hasMore, int? logEpoch})>
  fetchWorkflowActorTranscript(String sessionId, {int? beforeRowId}) async {
    requests.add((sessionId, beforeRowId));
    if (beforeRowId != null) {
      return (
        rows: [V4UserInputRow(rowId: 1, text: '更早的测试任务')],
        hasMore: false,
        logEpoch: 1,
      );
    }
    return (
      rows: [
        V4UserInputRow(rowId: 8, text: '分配给子代理的测试任务'),
        V4AssistantTextRow(rowId: 9, turnId: 't', text: '子代理答复'),
        V4AssistantTextRow(rowId: 10, turnId: 't', text: '：已完成核对'),
        V4ToolCallRow(
          rowId: 11,
          toolCallId: 'tool',
          toolName: 'Check',
          status: 'success',
        ),
      ],
      hasMore: true,
      logEpoch: 1,
    );
  }

  void complete() {
    state = state.copyWith(
      workflowRuns: state.workflowRuns.apply({
        'op': 'workflowRun.updated',
        'runId': 'live',
        'revision': 2,
        'run': {'status': 'completed'},
        'nodes': [
          {
            'siteId': 'node',
            'ordinal': 1,
            'phase': 'settled',
            'phaseName': '评审阶段',
          },
        ],
      }),
    );
  }

  @override
  Future<Map<String, dynamic>> fetchWorkflowJournal({
    String? runId,
    int? afterSequence,
  }) async {
    if (runId == null)
      return {
        'runs': [oldRun],
      };
    return {
      'events': afterSequence == null
          ? [
              {
                'sequence': 1,
                'type': 'phase-entered',
                'payload': {'name': '归档阶段'},
              },
            ]
          : [
              {'sequence': 2, 'type': 'run-settled', 'payload': {}},
            ],
      'hasMore': afterSequence == null,
    };
  }
}

class FixtureRelay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
}

void main() {
  test('snapshot, revision merge, keyed node replacement and removal', () {
    final snapshot = V4ConversationSnapshot.fromJson({
      'sessionId': 'fixture',
      'workflowRuns': {
        'revision': 1,
        'runs': [live],
      },
    });
    final update =
        V4Delta.fromJson({
              'op': 'workflowRun.updated',
              'revision': 2,
              'runId': 'live',
              'run': {'currentPhase': '施工阶段'},
              'nodes': [
                {'siteId': 'node', 'ordinal': 1, 'phase': 'settled'},
              ],
              'removedActors': [
                {'siteId': 'actor', 'ordinal': 1},
              ],
            })
            as V4WorkflowDelta;
    final applied = snapshot.workflowRuns.apply(update.raw);
    final run = applied.runs['live']!;
    expect(run.currentPhase, '施工阶段');
    expect(run.total, 3);
    expect(run.settled, 2);
    expect(run.nodes.length, 1);
    expect(run.actors, isEmpty);
    expect(applied.apply({...update.raw, 'revision': 1}), same(applied));
    expect(
      applied.apply({
        'op': 'workflowRun.removed',
        'runId': 'live',
        'revision': 3,
      }).runs,
      isEmpty,
    );
  });

  test('legacy workflow marker is separate from terminals and subagents', () {
    final now = DateTime(2026);
    final view = workflowRunsFor(
      ChatState(
        backgroundWorks: [
          V4BackgroundWork(
            workId: 'w',
            kind: 'workflow',
            title: 'legacy',
            startedAt: now,
          ),
          V4BackgroundWork(workId: 'b', kind: 'bash', startedAt: now),
        ],
      ),
    );
    expect(view.keys, ['w']);
    expect(view['w']?.isActive, isTrue);
    expect(view['w']?.total, 0);
  });

  test(
    'journal discovers detached runs with no push and terminal status wins',
    () {
      final discovered = workflowRunsFor(
        const ChatState(journalWorkflowRuns: {'live': WorkflowRun(live)}),
      );
      expect(discovered['live']?.isActive, isTrue);
      final completed = workflowRunsFor(
        const ChatState(
          workflowRuns: WorkflowRuns(runs: {'live': WorkflowRun(live)}),
          journalWorkflowRuns: {
            'live': WorkflowRun({'runId': 'live', 'status': 'completed'}),
          },
        ),
      );
      expect(completed['live']?.status, 'completed');
      expect(completed['live']?.currentPhase, '评审阶段');
    },
  );

  testWidgets(
    'directory loads live and completed runs, detail follows delta and archived events paginate',
    (t) async {
      final fake = FixtureChat();
      await t.pumpWidget(
        ProviderScope(
          overrides: [chatProvider(chat).overrideWith((_) => fake)],
          child: const MaterialApp(
            home: Scaffold(body: WorkflowDirectory(chat: chat)),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('执行中 · 1'), findsOneWidget);
      expect(find.text('旧工作流（无模板）'), findsOneWidget);
      await t.tap(find.text('仅用于测试的工作流'));
      await t.pumpAndSettle();
      expect(find.text('设计阶段'), findsOneWidget);
      expect(find.text('评审阶段'), findsWidgets);
      fake.complete();
      await t.pumpAndSettle();
      expect(find.text('已完成'), findsOneWidget);
      expect(find.text('2/3 节点已结束'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('执行中 · 0'), findsOneWidget);
      await t.tap(find.text('旧工作流（无模板）'));
      await t.pumpAndSettle();
      expect(find.text('归档阶段'), findsWidgets);
      await t.ensureVisible(find.text('运行事件'));
      await t.tap(find.text('运行事件'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('加载更多事件'));
      await t.tap(find.text('加载更多事件'));
      await t.pumpAndSettle();
      expect(find.text('运行结束'), findsOneWidget);
    },
  );

  test(
    'historical actor lookup uses exact site and ordinal plus cached transcript',
    () {
      final actors = workflowActorsFor(const WorkflowRun(live), [
        {
          'type': 'actor-created',
          'actorSessionId': 'old',
          'payload': {
            'actor': {'siteId': 'actor', 'ordinal': 2},
            'name': '评审员',
          },
        },
        {
          'eventType': 'node-settled',
          'payload': {
            'actor': {'siteId': 'actor', 'ordinal': 2},
            'cached': true,
            'sourceSessionId': 'cached-child',
          },
        },
      ]);
      expect(actors.length, 2);
      expect(
        actors.firstWhere((a) => a['ordinal'] == 1)['sessionId'],
        'child-live',
      );
      expect(
        actors.firstWhere((a) => a['ordinal'] == 2)['sessionId'],
        'cached-child',
      );
    },
  );

  testWidgets(
    'tap actor opens only the child transcript, with paging and collapsed tools',
    (t) async {
      final fake = FixtureChat();
      await t.pumpWidget(
        ProviderScope(
          overrides: [chatProvider(chat).overrideWith((_) => fake)],
          child: const MaterialApp(
            home: WorkflowRunDetail(chat: chat, initial: WorkflowRun(live)),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(find.text('评审员')).dy,
        lessThan(
          t.getTopLeft(find.byKey(const ValueKey('workflow-stages'))).dy,
        ),
      );
      await t.tap(find.text('评审员'));
      await t.pumpAndSettle();
      expect(fake.requests, [('child-live', null)]);
      expect(find.text('分配给子代理的测试任务'), findsOneWidget);
      expect(find.text('子代理答复：已完成核对'), findsOneWidget);
      expect(find.text('Check'), findsNothing);
      await t.tap(find.text('执行记录 · 1'));
      await t.pumpAndSettle();
      expect(find.text('Check'), findsOneWidget);
      await t.tap(find.text('加载更早消息'));
      await t.pumpAndSettle();
      expect(fake.requests.last, ('child-live', 8));
      expect(find.text('更早的测试任务'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('App island tap opens overview and long press opens usage', (
    t,
  ) async {
    int overview = 0, usage = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: ChatIslandBand(
              padTop: 62,
              gauge: const IslandGaugeData(
                ctxRatio: .6,
                ctxText: '60k',
                quotaRatio: .3,
                quotaText: '30%',
              ),
              isDark: false,
              onOpenActivity: () async {
                overview++;
              },
              onOpenUsage: () async {
                usage++;
              },
            ),
          ),
        ),
      ),
    );
    final target = find.bySemanticsLabel('任务概览');
    expect(target, findsOneWidget);
    await t.tap(target);
    await t.pumpAndSettle();
    expect((overview, usage), (1, 0));
    await t.longPress(target);
    await t.pumpAndSettle();
    expect((overview, usage), (1, 1));
  });
}
