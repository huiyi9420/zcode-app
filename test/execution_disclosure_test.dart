import 'package:zcode_app/features/chat/widgets/work_hint_words.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/features/chat/widgets/message_bubble.dart';
import 'package:zcode_app/features/chat/widgets/plan_card.dart';
import 'package:zcode_app/features/chat/widgets/work_history.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const shell = ToolActivity(
  toolCallId: 'fixture-tool',
  toolName: 'Bash',
  status: 'running',
  input: {'command': 'echo synthetic-only'},
);
const synthPlan = ToolActivity(
  toolCallId: 'fixture-plan',
  toolName: 'ExitPlanMode',
  status: 'pendingApproval',
  input: {'plan': 'Review this fixture'},
);

Widget screen({
  List<MessagePart> parts = const [],
  bool running = true,
  bool auto = false,
  bool legacy = false,
  bool interrupted = false,
  bool reduceMotion = false,
  List<PlanItem> plan = const [],
  bool playful = false,
  bool ios = false,
  bool reverse = false,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      reverse: reverse,
      child: MessageBubble(
        message: DisplayMessage(
          id: 'fixture-turn',
          role: 'assistant',
          content: legacy ? '旧版正文' : '',
          isStreaming: running,
          interrupted: interrupted,
          parts: parts,
          thought: legacy ? '旧版思考片段' : null,
          activities: legacy ? const [shell] : const [],
        ),
        autoExpandExecution: auto,
        livePlan: plan,
        playfulWorkHints: playful,
        theme: ThemeData(
          platform: ios ? TargetPlatform.iOS : TargetPlatform.android,
        ),
        workspacePath: '/fixture',
      ),
    ),
  ),
);

void main() {
  const mixed = [
    ThoughtPart('前面想法'),
    TextPart('正文第一段'),
    StepPart(false),
    ToolPart(shell),
    ThoughtPart('后面想法'),
    TextPart('正文第二段'),
    ToolPart(shell),
    ThoughtPart('仍在运行'),
  ];

  testWidgets('all diagnostics collapse, prose remains and plan is outside', (
    tester,
  ) async {
    await tester.pumpWidget(
      screen(parts: [...mixed, const ToolPart(synthPlan)]),
    );
    expect(find.byType(PlanCard), findsOneWidget);
    expect(find.text('工作中'), findsOneWidget);
    expect(find.byType(ZWorkIndicator), findsOneWidget);
    final preview = find.byKey(const ValueKey('live-execution-preview'));
    expect(preview, findsOneWidget);
    expect(find.textContaining('仍在运行', findRichText: true), findsOneWidget);
    expect(find.text('正文第一段', findRichText: true), findsOneWidget);
    expect(find.text('正文第二段', findRichText: true), findsOneWidget);
    expect(find.text('思考过程'), findsNothing);
    expect(find.textContaining('Bash'), findsNothing);
    await tester.ensureVisible(find.text('工作中'));
    await tester.tap(find.text('工作中'));
    await tester.pump();
    expect(find.text('思考过程'), findsNWidgets(3));
    expect(preview, findsNothing);
    expect(find.textContaining('Bash'), findsWidgets);

    await tester.pumpWidget(screen(parts: mixed, running: false));
    expect(find.byType(ZWorkIndicator), findsNothing);
    expect(find.text('思考过程'), findsNWidgets(3));
    await tester.tap(find.text('已工作'));
    await tester.pumpAndSettle();
    expect(find.text('思考过程'), findsNothing);
  });

  testWidgets('iOS opens upwards and keeps live details above the footer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 400);
    addTearDown(tester.view.reset);

    final older = List<MessagePart>.generate(
      35,
      (i) => ThoughtPart('older-$i', isStreaming: false),
    );
    Future<void> show(List<MessagePart> parts, {bool running = true}) =>
        tester.pumpWidget(
          screen(
            parts: parts,
            ios: true,
            reverse: true,
            running: running,
            reduceMotion: true,
          ),
        );
    final footer = find.byType(TurnStatusLine);
    final preview = find.byKey(const ValueKey('live-execution-preview'));
    final status = find.text('工作中');
    final thoughts = find.text('思考过程');
    double y(Finder finder) => tester.getCenter(finder).dy;

    await show([...older, const ThoughtPart('当前思考', isStreaming: true)]);
    expect(thoughts, findsNothing);
    expect(
      find.descendant(of: footer, matching: find.byIcon(Icons.expand_less)),
      findsOneWidget,
    );
    await tester.tap(status);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(thoughts, findsNWidgets(36));
    expect(y(thoughts.last), lessThan(y(preview)));
    expect(y(preview), lessThan(y(status)));
    expect(status.hitTestable(), findsOneWidget);

    await show([...older, const ToolPart(shell)]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      find.textContaining('调用工具  Bash', findRichText: true),
      findsOneWidget,
    );
    expect(y(preview), lessThan(y(status)));
    expect(status.hitTestable(), findsOneWidget);
    await tester.tap(status);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(thoughts, findsNothing);
    expect(status.hitTestable(), findsOneWidget);

    await tester.tap(status);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await show([...older, const ToolPart(shell)], running: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(preview, findsNothing);
    expect(find.text('已工作').hitTestable(), findsOneWidget);
    expect(y(thoughts.last), lessThan(y(find.text('已工作'))));
  });

  testWidgets('the work indicator appears before the first event', (
    tester,
  ) async {
    await tester.pumpWidget(screen());
    expect(find.text('工作中'), findsOneWidget);
    expect(find.byType(ZWorkIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 5200));
    await tester.pumpWidget(screen(parts: mixed));
    expect(find.byType(ZWorkIndicator), findsOneWidget);
    expect(find.text('思考过程'), findsNothing);
    await tester.pumpWidget(
      screen(parts: mixed, running: false, interrupted: true),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ZWorkIndicator), findsNothing);
    expect(find.text('已停止'), findsOneWidget);
  });

  testWidgets('legacy cache groups tools and auto-expand is opt-in', (
    tester,
  ) async {
    await tester.pumpWidget(screen(legacy: true, reduceMotion: true));
    expect(find.text('思考过程'), findsNothing);
    expect(
      find.textContaining('调用工具  Bash', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('echo synthetic-only'), findsNothing);
    // In reduced-motion mode the decorative Z is static and can settle.
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      screen(legacy: true, auto: true, reduceMotion: true),
    );
    expect(find.text('旧版思考片段'), findsOneWidget);
    expect(find.textContaining('Bash'), findsWidgets);
  });
  testWidgets('one live row switches thought to tool to todo to done', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(280, 800);
    addTearDown(tester.view.reset);
    const plan = [
      PlanItem(
        content: '前置校验',
        status: TodoStatus.completed,
        priority: TodoPriority.medium,
      ),
      PlanItem(
        content: '下一项',
        status: TodoStatus.pending,
        priority: TodoPriority.medium,
      ),
      PlanItem(
        content: '编写交付报告',
        status: TodoStatus.inProgress,
        priority: TodoPriority.medium,
      ),
    ];
    final preview = find.byKey(const ValueKey('live-execution-preview'));
    await tester.pumpWidget(
      screen(parts: const [ThoughtPart('最初片段', isStreaming: true)], plan: plan),
    );
    expect(
      find.textContaining('正在思考  最初片段', findRichText: true),
      findsOneWidget,
    );
    await tester.pumpWidget(
      screen(
        parts: [ThoughtPart('${'此前内容' * 300}最新片段🌟', isStreaming: true)],
        plan: plan,
      ),
    );
    expect(find.textContaining('最新片段🌟', findRichText: true), findsOneWidget);
    expect(find.textContaining('最初片段', findRichText: true), findsNothing);
    await tester.pumpWidget(
      screen(
        parts: const [ThoughtPart('最初片段', isStreaming: false), ToolPart(shell)],
        plan: plan,
      ),
    );
    expect(preview, findsOneWidget);
    expect(
      find.textContaining('调用工具  Bash', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('echo synthetic-only'), findsNothing);
    expect(find.textContaining('编写交付报告', findRichText: true), findsNothing);
    await tester.pumpWidget(
      screen(
        parts: const [
          ThoughtPart('不能把已结束的思考当成实时', isStreaming: false),
          TextPart('正文'),
        ],
        plan: plan,
      ),
    );
    expect(
      find.textContaining('待办 1/3  编写交付报告', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('下一项', findRichText: true), findsNothing);
    await tester.pumpWidget(screen(running: false, plan: plan));
    expect(preview, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playful copy is opt-in and never obscures an approval', (
    tester,
  ) async {
    const read = ToolPart(
      ToolActivity(toolCallId: 'read', toolName: 'Read', status: 'running'),
    );
    const waiting = ToolPart(
      ToolActivity(
        toolCallId: 'edit',
        toolName: 'Edit',
        status: 'pendingApproval',
      ),
    );
    await tester.pumpWidget(screen(parts: const [read]));
    expect(find.text('工作中'), findsOneWidget);
    expect(find.textContaining('工作中 · '), findsNothing);

    await tester.pumpWidget(screen(playful: true, parts: const [read]));
    final readHint = tester.widget<Text>(find.textContaining('工作中 · ')).data!;
    expect(
      wordsForWorkHintStyle(
        WorkHintKind.reading,
        WorkHintStyle.light,
      ).map((word) => '工作中 · $word'),
      contains(readHint),
    );
    await tester.pumpWidget(screen(playful: true, parts: const [read]));
    expect(find.text(readHint), findsOneWidget);
    await tester.pump(const Duration(seconds: 18));
    final rotated = tester.widget<Text>(find.textContaining('工作中 · ')).data!;
    expect(rotated, isNot(readHint));
    expect(
      wordsForWorkHintStyle(
        WorkHintKind.reading,
        WorkHintStyle.light,
      ).map((word) => '工作中 · $word'),
      contains(rotated),
    );
    expect(
      find.textContaining('调用工具  Read', findRichText: true),
      findsOneWidget,
    );

    await tester.pumpWidget(
      screen(
        playful: true,
        parts: const [ThoughtPart('fixture', isStreaming: true)],
      ),
    );
    final thinking = tester.widget<Text>(find.textContaining('工作中 · ')).data!;
    expect(
      wordsForWorkHintStyle(
        WorkHintKind.thinking,
        WorkHintStyle.light,
      ).map((word) => '工作中 · $word'),
      contains(thinking),
    );
    expect(
      find.byKey(const ValueKey('desktop-thinking-brain')),
      findsOneWidget,
    );
    expect(find.text(rotated), findsNothing);

    await tester.pumpWidget(screen(playful: true, parts: const [waiting]));
    expect(find.text('工作中'), findsOneWidget);
    expect(
      find.textContaining('等待确认  Edit', findRichText: true),
      findsOneWidget,
    );

    await tester.pumpWidget(screen(playful: true, running: false));
    expect(find.text('已工作'), findsNothing); // No execution rows in the fixture.
    expect(find.textContaining(' · '), findsNothing);
  });

  test('completed and superseded events do not masquerade as live', () {
    expect(
      latestExecutionPreview(const [ThoughtPart('已结束', isStreaming: false)]),
      isNull,
    );
    expect(
      latestExecutionPreview(const [ToolPart(shell), TextPart('开始输出答复')]),
      isNull,
    );
    const waiting = ToolActivity(
      toolCallId: 'wait',
      toolName: 'Edit',
      status: 'pendingApproval',
      input: {'path': '/private/file'},
      result: 'not for preview',
    );
    final preview = latestExecutionPreview(const [ToolPart(waiting)]);
    expect(preview?.label, '等待确认');
    expect(preview?.detail, 'Edit');
  });
  testWidgets('activity cue moves once on a new event, without moving the Z', (
    tester,
  ) async {
    const read = ToolPart(
      ToolActivity(toolCallId: 'read', toolName: 'Read', status: 'running'),
    );
    const search = ToolPart(
      ToolActivity(toolCallId: 'search', toolName: 'Grep', status: 'running'),
    );
    const waiting = ToolPart(
      ToolActivity(
        toolCallId: 'search',
        toolName: 'Grep',
        status: 'pendingApproval',
      ),
    );
    final cue = find.byKey(const ValueKey('live-execution-icon-cue'));
    await tester.pumpWidget(screen(playful: true));
    await tester.pumpWidget(screen(playful: true, parts: const [read]));
    await tester.pump(const Duration(milliseconds: 110));
    expect(cue, findsOneWidget);
    expect(find.byType(ZWorkIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 320));
    expect(cue, findsNothing);
    await tester.pumpWidget(screen(playful: true, parts: const [read]));
    await tester.pump(const Duration(milliseconds: 100));
    expect(cue, findsNothing);

    await tester.pumpWidget(screen(playful: true, parts: const [search]));
    await tester.pump(const Duration(milliseconds: 75));
    expect(cue, findsOneWidget);
    await tester.pumpWidget(screen(playful: true, parts: const [waiting]));
    expect(cue, findsNothing);
    expect(find.textContaining('等待确认', findRichText: true), findsOneWidget);
  });

  testWidgets(
    'todo completion marks once; switch and reduce motion stay static',
    (tester) async {
      PlanItem todo(String label, TodoStatus status) => PlanItem(
        content: label,
        status: status,
        priority: TodoPriority.medium,
      );
      final start = [
        todo('整理资料', TodoStatus.inProgress),
        todo('写报告', TodoStatus.pending),
      ];
      final advanced = [
        todo('整理资料', TodoStatus.completed),
        todo('写报告', TodoStatus.inProgress),
      ];
      final cue = find.byKey(const ValueKey('live-execution-icon-cue'));
      await tester.pumpWidget(screen(playful: true, plan: start));
      expect(cue, findsNothing);
      await tester.pumpWidget(screen(playful: true, plan: advanced));
      await tester.pump(const Duration(milliseconds: 100));
      expect(cue, findsOneWidget);
      expect(
        find.descendant(of: cue, matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(cue, findsNothing);
      expect(find.textContaining('待办 1/2', findRichText: true), findsOneWidget);

      await tester.pumpWidget(
        screen(playful: true, plan: start, reduceMotion: true),
      );
      await tester.pumpWidget(
        screen(playful: true, plan: advanced, reduceMotion: true),
      );
      expect(cue, findsNothing);
      await tester.pumpWidget(screen(plan: start));
      await tester.pumpWidget(screen(plan: advanced));
      expect(cue, findsNothing);
    },
  );
}
