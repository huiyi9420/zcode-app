import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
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

void main() {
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
