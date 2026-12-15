import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/shared/widgets/reveal_drawer.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/features/chat/widgets/chat_keyboard_dismiss_region.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const path = '/keyboard-fixture';
const chat = ChatRef(workspacePath: path, workspaceIdentity: path);

class _FixtureRelay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
}

class _FixtureChat extends ChatNotifier {
  _FixtureChat(bool empty)
    : super(
        _FixtureRelay(),
        chat,
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      ) {
    state = ChatState(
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
