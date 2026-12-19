import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/git_api.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/features/chat/widgets/composer_status.dart';
import 'package:zcode_app/providers/chat_provider.dart';
import 'package:zcode_app/providers/git_provider.dart';

V4BackgroundWork work(String id, String child) => V4BackgroundWork(
  workId: id,
  childSessionId: child,
  kind: 'subagent',
  title: child,
  startedAt: DateTime.utc(2026),
  blocked: id == 'paused',
);
DisplayMessage history(List<MessagePart> parts) =>
    DisplayMessage(id: 'older', role: 'assistant', content: '', parts: parts);
SubagentPart node(String id) => SubagentPart(
  subagentType: 'Explore',
  status: 'running',
  summaryText: 'historic',
  rowIdKey: id,
  childSessionId: id,
);

void main() {
  test(
    'live V4 running projection survives absent message rows and dedupes fallback',
    () {
      final projection = V4Subagents.fromJson({
        'revision': 8,
        'childSessionIds': ['a', 'b'],
        'endedTotal': 1,
        'running': [
          {
            'childSessionId': 'a',
            'subagentType': 'Review',
            'title': '审查',
            'status': 'blocked',
          },
          {'childSessionId': '', 'title': 'invalid'},
        ],
      });
      final state = ChatState(
        messages: [
          history([node('stale')]),
        ],
        subagents: projection,
        backgroundWorks: [
          work('a-control', 'a'),
          work('paused', 'b'),
          work('dup1', 'duplicate'),
          work('dup2', 'duplicate'),
        ],
      );
      final active = liveSubagentsFor(state);
      expect(active.map((part) => part.childSessionId), ['a', 'b']);
      expect(active.first.status, 'blocked');
      expect(active.first.summaryText, '审查');
      expect(active.last.status, 'blocked');
      expect(
        state
            .copyWith(subagents: V4Subagents(running: const []))
            .subagents
            ?.running,
        isEmpty,
      );
      expect(state.copyWith(replaceSubagents: true).subagents, isNull);
    },
  );
  test(
    'empty authoritative projection wins over historical running subtitle',
    () {
      final stale = history([node('stale')]);
      expect(
        liveSubagentsFor(
          ChatState(
            messages: [stale],
            subagents: V4Subagents(running: const []),
          ),
        ),
        isEmpty,
      );
      expect(
        liveSubagentsFor(ChatState(messages: [stale])).single.childSessionId,
        'stale',
      );
    },
  );
  test(
    'workspace counting does not double count the same file under two sections',
    () {
      final changes = [
        {'repoRelativePath': 'a', 'isStaged': false, 'added': 3, 'removed': 1},
        {'repoRelativePath': 'a', 'isStaged': true, 'added': 5},
        {'repoRelativePath': 'b', 'isStaged': false, 'removed': 7},
        {'repoRelativePath': 'b', 'isStaged': false, 'removed': 7},
      ].map(GitChange.fromJson);
      expect(summarizeComposerChanges(changes), (
        files: 2,
        added: 8,
        removed: 8,
      ));
    },
  );
  testWidgets('one active shortcut fits phone width without duplicate chips', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ComposerStatusBar(
            plan: const [
              PlanItem(content: '完成步骤', status: TodoStatus.completed),
              PlanItem(content: '运行步骤', status: TodoStatus.inProgress),
            ],
            responding: true,
            active: 1,
            onPlan: () => taps.add('plan'),
            onAgents: () => taps.add('agents'),
          ),
        ),
      ),
    );
    expect(find.text('处理中 1/2'), findsOneWidget);
    expect(find.text('活跃中 1'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byTooltip('查看活跃任务'),
        matching: find.byKey(const ValueKey('composer-active-monitor')),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.account_tree_outlined), findsNothing);
    expect(find.textContaining('工作流'), findsNothing);
    expect(find.textContaining('文件变更', findRichText: true), findsNothing);
    for (final label in ['查看任务进度', '查看活跃任务']) {
      await tester.tap(find.byTooltip(label));
      await tester.pump();
    }
    expect(taps, ['plan', 'agents']);
    expect(tester.takeException(), isNull);
  });
}
