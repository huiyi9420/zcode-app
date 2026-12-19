import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/shared/widgets/reveal_drawer.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/features/chat/widgets/chat_keyboard_dismiss_region.dart';
import 'package:zcode_app/features/chat/widgets/approval_cards.dart';
import 'package:zcode_app/features/chat/widgets/question_sheet.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const path = '/keyboard-fixture';
const chat = ChatRef(workspacePath: path, workspaceIdentity: path);

class _FixtureRelay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
}

class _FixtureChat extends ChatNotifier {
  _FixtureChat(
    bool empty, {
    String? pendingPlan,
    List<PlanItem> plan = const [],
  }) : super(
         _FixtureRelay(),
         chat,
         preferredModelReader: () => null,
         preferredModelSetter: (_) {},
         mergeDiscovered: (_) {},
       ) {
    state = ChatState(
      pendingPlan: pendingPlan,
      plan: plan,
      messages: empty
          ? const []
          : List.generate(
              16,
              (i) => DisplayMessage(
                id: 'fixture-$i',
                role: 'user',
                content: '第 $i 条聊天记录',
                createdAt: DateTime(2026),
              ),
            ),
    );
  }

  void ask(AskUserQuestion question) {
    state = state.copyWith(pendingQuestion: question);
  }

  Map<int, String>? submittedCustom;

  @override
  Future<void> answerInlineQuestion(
    String questionId, {
    bool decline = false,
    Map<int, List<String>> selectedValues = const {},
    Map<int, String> customAnswers = const {},
  }) async {
    if (!decline) submittedCustom = customAnswers;
  }

  String? skippedQuestion;
  String? skippedText;

  @override
  Future<bool> sendMessageSkippingQuestion(
    String content,
    String questionId,
  ) async {
    skippedQuestion = questionId;
    skippedText = content;
    return false; // Simulate rejection so the text must be restored.
  }

  @override
  Future<void> loadOlder() async {}
}

V4Frame _snapshot(String epoch, int first, int last, {int? count}) => V4Frame(
  topic: 'conversation/fixture',
  subscriptionId: epoch,
  fromSeq: 0,
  toSeq: 0,
  sentAt: DateTime(2026),
  payload: V4SnapshotPayload(
    V4ConversationSnapshot(
      sessionId: 'fixture',
      logEpoch: epoch,
      control: V4Control(phase: 'draft'),
      config: V4Config(),
      meta: V4Meta(),
      rows: V4Rows(
        totalCount: count ?? last,
        window: [
          for (var i = first; i <= last; i++)
            V4UserInputRow(rowId: i, text: '历史消息 $i'),
        ],
      ),
    ),
  ),
);

Future<FocusNode> mountPlanRoute(
  WidgetTester tester,
  _FixtureChat fixture,
) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 900);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [chatProvider(chat).overrideWith((_) => fixture)],
      child: MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: const ChatScreen(workspaceKey: path),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final input = find.byType(TextField).last;
  await tester.tap(input);
  await tester.enterText(input, '保留规划草稿');
  tester.view.viewInsets = const FakeViewPadding(bottom: 240);
  await tester.pumpAndSettle();
  final focus = tester.widget<TextField>(input).focusNode!;
  expect(focus.hasFocus, isTrue);
  expect(tester.testTextInput.isVisible, isTrue);
  return focus;
}

void main() {
  testWidgets('iOS 阅读旧消息时斜滑不误开，重连尾部快照不挪动阅读位置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final fixture = _FixtureChat(true)
      ..debugHandleFrameForTest(_snapshot('a', 1, 50));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatProvider(chat).overrideWith((_) => fixture)],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: const ChatScreen(workspaceKey: path),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scrollView = find.descendant(
      of: find.byType(ChatKeyboardDismissRegion),
      matching: find.byType(CustomScrollView),
    );
    final scroll = tester.widget<CustomScrollView>(scrollView).controller!;
    final reveal = tester.state<RevealDrawerState>(find.byType(RevealDrawer));
    for (var i = 0; i < 5; i++) {
      await tester.drag(scrollView, const Offset(0, 235));
      await tester.pumpAndSettle();
    }
    final start = await tester.startGesture(const Offset(110, 360));
    await start.moveBy(
      const Offset(30, 5),
    ); // slight shoulder before vertical motion
    await tester.pump(const Duration(milliseconds: 16));
    expect(reveal.isOpen, isFalse);
    await start.moveBy(const Offset(0, 80));
    await start.up();
    await tester.pumpAndSettle();
    final offset = scroll.offset;
    final viewport = tester.getRect(scrollView);
    final anchor = find
        .textContaining('历史消息 ')
        .evaluate()
        .map((e) => find.byWidget(e.widget))
        .firstWhere((f) => viewport.deflate(70).contains(tester.getCenter(f)));
    final label = tester.widget<Text>(anchor);
    final text = label.data ?? label.textSpan!.toPlainText();
    final before = tester.getCenter(find.text(text));
    fixture.debugHandleFrameForTest(_snapshot('a', 42, 55));
    await tester.pumpAndSettle();
    expect(fixture.state.messages.first.id, 'row_1');
    expect(fixture.state.messages.last.id, 'row_55');
    expect(scroll.offset, closeTo(offset, 0.5));
    expect(tester.getCenter(find.text(text)).dy, closeTo(before.dy, 0.5));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('同一日志保留历史前缀；换纪元或缩短后不留旧内容', () {
    final fixture = _FixtureChat(true);
    addTearDown(fixture.dispose);
    fixture.debugHandleFrameForTest(_snapshot('a', 1, 10));
    fixture.debugHandleFrameForTest(_snapshot('a', 7, 12));
    expect(
      fixture.state.messages.map((m) => m.id),
      List.generate(12, (i) => 'row_${i + 1}'),
    );
    fixture.debugHandleFrameForTest(_snapshot('a', 1, 5));
    expect(fixture.state.messages.last.id, 'row_5');
    fixture.debugHandleFrameForTest(_snapshot('b', 6, 8));
    expect(fixture.state.messages.map((m) => m.id), [
      'row_6',
      'row_7',
      'row_8',
    ]);
  });

  for (final long in [false, true]) {
    testWidgets('iOS downward swipe on plan dismisses keyboard (long: $long)', (
      tester,
    ) async {
      final plan = long
          ? List.generate(40, (i) => '- 规划步骤 ${i + 1}').join('\n')
          : '短规划';
      final focus = await mountPlanRoute(
        tester,
        _FixtureChat(false, pendingPlan: plan),
      );
      final reader = find
          .descendant(
            of: find.byType(PlanApprovalCard),
            matching: find.byType(SingleChildScrollView),
          )
          .first;
      final center = tester.getCenter(reader);
      final up = await tester.startGesture(center);
      await up.moveBy(const Offset(0, -25));
      await up.moveBy(const Offset(0, -35));
      await up.up();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      final down = await tester.startGesture(center);
      await down.moveBy(const Offset(0, 20));
      await down.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(focus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      await down.up();
      expect(find.text('保留规划草稿'), findsOneWidget);
      expect(find.text('批准并继续'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'iOS task list hides keyboard and blocks the covered composer until closed',
    (tester) async {
      final focus = await mountPlanRoute(tester, _FixtureChat(false));
      final reveal = tester.state<RevealDrawerState>(find.byType(RevealDrawer));
      final gesture = await tester.startGesture(const Offset(15, 410));
      await gesture.moveBy(const Offset(235, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(reveal.isOpen, isTrue);
      expect(focus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(focus.canRequestFocus, isFalse);
      focus.requestFocus();
      await tester.pump();
      expect(focus.hasFocus, isFalse);
      reveal.close();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('保留规划草稿'), findsOneWidget);
      await tester.tap(find.byType(TextField).last);
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('opening the iOS task progress sheet dismisses the keyboard', (
    tester,
  ) async {
    final focus = await mountPlanRoute(
      tester,
      _FixtureChat(
        false,
        plan: const [
          PlanItem(
            content: '合成任务',
            status: TodoStatus.inProgress,
            priority: TodoPriority.medium,
          ),
        ],
      ),
    );
    await tester.tap(find.text('处理中 0/1'));
    await tester.pumpAndSettle();
    expect(find.text('任务进度 0/1'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(focus.hasFocus, isFalse);
    Navigator.of(tester.element(find.text('任务进度 0/1'))).pop();
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isFalse);
    expect(find.text('保留规划草稿'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'iOS inline question does not steal focus and its keyboard can be dismissed',
    (tester) async {
      final fixture = _FixtureChat(false);
      final composerFocus = await mountPlanRoute(tester, fixture);
      // A new interaction arrives while a chat draft is being typed.
      fixture.ask(
        const AskUserQuestion(
          callId: 'fixture-interaction',
          questions: [QuestionItem(question: '用于回归的合成问题')],
        ),
      );
      await tester.pumpAndSettle();
      expect(composerFocus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester.widget<QuestionForm>(find.byType(QuestionForm)).inline,
        isTrue,
      );

      final answer = find.widgetWithText(TextField, '输入你的回答…');
      await tester.tap(answer);
      await tester.enterText(answer, '尚未提交的回答');
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      final submit = find.text('提交回答');
      expect(tester.getBottomLeft(submit).dy, lessThan(660));
      final reader = find
          .ancestor(of: answer, matching: find.byType(SingleChildScrollView))
          .first;
      final origin = tester.getTopLeft(reader) + const Offset(45, 16);
      final gesture = await tester.startGesture(origin);
      await gesture.moveBy(const Offset(0, 20));
      await gesture.moveBy(const Offset(0, 45));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('尚未提交的回答'), findsOneWidget);
      expect(fixture.submittedCustom, isNull);

      // The keyboard's Done also only ends editing; submission remains separate.
      await tester.tap(answer);
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(fixture.submittedCustom, isNull);
      expect(fixture.skippedText, isNull);
      expect(find.text('尚未提交的回答'), findsOneWidget);
      expect(find.text('保留规划草稿'), findsOneWidget);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();

      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(fixture.submittedCustom, {0: '尚未提交的回答'});
      expect(composerFocus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('保留规划草稿'), findsOneWidget);

      final composer = find.widgetWithText(TextField, '直接发消息可跳过提问');
      await tester.tap(composer);
      await tester.enterText(composer, '不用按选项，继续我的方案');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(fixture.skippedQuestion, 'fixture-interaction');
      expect(fixture.skippedText, '不用按选项，继续我的方案');
      expect(find.text('不用按选项，继续我的方案'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final empty in [false, true]) {
    testWidgets(
      'iOS chat route uses the window keyboard inset (empty: $empty)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chatProvider(chat).overrideWith((_) => _FixtureChat(empty)),
            ],
            child: MaterialApp(
              theme: ThemeData(platform: TargetPlatform.iOS),
              home: const ChatScreen(workspaceKey: path),
            ),
          ),
        );
        await tester.pump();
        final composer = find.byType(TextField).last;
        await tester.tap(composer);
        await tester.enterText(composer, '保留草稿');
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.pump();
        final region = find.byType(ChatKeyboardDismissRegion);
        final widget = tester.widget<ChatKeyboardDismissRegion>(region);
        expect(widget.keyboardVisible, isTrue);
        expect(widget.composerFocus.hasFocus, isTrue);
        final bottomWithKeyboard = tester.getBottomLeft(region).dy;
        final center = tester.getCenter(region);
        final gesture = await tester.startGesture(center);
        await gesture.moveBy(const Offset(0, 20));
        await gesture.moveBy(const Offset(0, 45));
        await gesture.up();
        await tester.pump();
        expect(widget.composerFocus.hasFocus, isFalse);
        expect(find.text('保留草稿'), findsOneWidget);
        tester.view.resetViewInsets();
        await tester.pump();
        expect(
          tester.getBottomLeft(region).dy,
          greaterThan(bottomWithKeyboard + 200),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}
