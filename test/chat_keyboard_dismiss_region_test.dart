import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/features/chat/widgets/chat_keyboard_dismiss_region.dart';

const region = ValueKey('chat');
const composer = ValueKey('composer');
const table = ValueKey('table');

Future<FocusNode> mountChat(
  WidgetTester tester, {
  bool keyboardVisible = true,
  bool reverse = true,
  bool short = false,
}) async {
  final focus = FocusNode();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            Expanded(
              child: ChatKeyboardDismissRegion(
                keyboardVisible: keyboardVisible,
                composerFocus: focus,
                child: CustomScrollView(
                  key: region,
                  reverse: reverse,
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
                  slivers: [
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 80,
                        child: ListView(
                          key: table,
                          scrollDirection: Axis.horizontal,
                          children: const [SizedBox(width: 1200)],
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(height: short ? 30 : 2000),
                    ),
                  ],
                ),
              ),
            ),
            TextField(key: composer, focusNode: focus),
          ],
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(composer));
  await tester.enterText(find.byKey(composer), '保留我的草稿');
  await tester.pump();
  expect(focus.hasFocus, isTrue);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
  });
  return focus;
}

void main() {
  testWidgets('drag down dismisses before release and retains draft', (
    tester,
  ) async {
    final focus = await mountChat(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(region)),
    );
    await gesture.moveBy(const Offset(0, 20));
    await gesture.moveBy(const Offset(0, 32));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    expect(find.text('保留我的草稿'), findsOneWidget);
    await gesture.up();
    await tester.tap(find.byKey(composer));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('upward drag and inertia do not dismiss', (tester) async {
    final focus = await mountChat(tester);
    await tester.fling(find.byKey(region), const Offset(0, -140), 1400);
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('nested horizontal scroll does not dismiss', (tester) async {
    final focus = await mountChat(tester);
    await tester.drag(find.byKey(table), const Offset(-100, 8));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('downward overscroll works without scrollable content', (
    tester,
  ) async {
    final focus = await mountChat(tester, short: true, reverse: false);
    await tester.drag(find.byKey(region), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isFalse);
  });

  testWidgets('synthetic scrolling does not clear keyboard focus', (
    tester,
  ) async {
    final focus = await mountChat(tester);
    final scroll = tester.state<ScrollableState>(
      find
          .descendant(of: find.byKey(region), matching: find.byType(Scrollable))
          .first,
    );
    scroll.position.jumpTo(50);
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('without software keyboard physical drag leaves focus alone', (
    tester,
  ) async {
    final focus = await mountChat(tester, keyboardVisible: false);
    await tester.drag(find.byKey(region), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
  });
}
