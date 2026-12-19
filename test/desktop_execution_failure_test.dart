import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/features/chat/widgets/message_bubble.dart';
import 'package:zcode_app/features/chat/widgets/work_history.dart';
import 'package:zcode_app/providers/chat_provider.dart';

class _Relay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();

  @override
  Future<void> ensureBridgeOpen(
    String workspaceKey, {
    String? taskId,
    String? taskHostId,
    Map<String, dynamic>? project,
  }) => Completer<void>().future;
}

void main() {
  const error = {
    'source': 'provider',
    'code': 'unknown',
    'at': 1700000000000,
    'recoverable': false,
    'message': 'fixture raw URL and fake bearer secret',
    'detail': 'should never appear in the preview',
  };

  test('snapshot distinguishes failure, normal completion and stopped', () {
    final n = ChatNotifier(
      _Relay(),
      const ChatRef(workspacePath: '/fixture', taskId: 'session'),
      preferredModelReader: () => null,
      preferredModelSetter: (_) {},
      mergeDiscovered: (_) {},
    );
    addTearDown(n.dispose);

    V4Frame frame(V4FramePayload payload, int seq) => V4Frame(
      topic: 'conversation/session',
      subscriptionId: 'fixture-subscription',
      fromSeq: seq - 1,
      toSeq: seq,
      sentAt: DateTime(2026),
      payload: payload,
    );
    Map<String, dynamic> header(int id, String state) => {
      'kind': 'turnHeader',
      'rowId': id,
      'turnId': 'turn-$id',
      'state': state,
      'startedAt': 1700000000000,
      if (state != 'running') 'activeMs': 1000,
    };

    n.debugHandleFrameForTest(
      frame(
        V4SnapshotPayload(
          V4ConversationSnapshot.fromJson({
            'sessionId': 'session',
            'logEpoch': 'epoch',
            'control': {'phase': 'error', 'lastError': error},
            'rows': {
              'window': [
                header(1, 'failed'),
                header(2, 'completedInterrupted'),
                {
                  'kind': 'reasoning',
                  'rowId': 3,
                  'turnId': 'turn-2',
                  'state': 'interrupted',
                  'text': 'fixture',
                },
                header(4, 'completedSuccess'),
                {
                  'kind': 'assistantText',
                  'rowId': 5,
                  'turnId': 'turn-4',
                  'state': 'complete',
                  'text': 'done',
                },
              ],
            },
          }),
        ),
        1,
      ),
    );
    expect(n.state.remoteExecutionError, startsWith('模型请求失败'));
    expect(n.state.remoteExecutionError, isNot(contains('bearer')));
    expect(n.state.isResponding, isFalse);
    final turns = n.state.messages;
    expect(turns.map((m) => m.failed), [true, false, false]);
    expect(turns.map((m) => m.interrupted), [false, true, false]);
    expect(turns.first.content, isEmpty);

    n.debugHandleFrameForTest(
      frame(
        V4DeltasPayload([
          const V4StateUpdated({
            'control': {'phase': 'running', 'lastError': error},
          }),
        ]),
        2,
      ),
    );
    expect(n.state.remoteExecutionError, isNull);
    expect(n.state.isResponding, isTrue);

    n.debugHandleFrameForTest(
      frame(
        V4DeltasPayload([
          const V4StateUpdated({
            'control': {'phase': 'error', 'lastError': error},
          }),
        ]),
        3,
      ),
    );
    expect(n.state.remoteExecutionError, startsWith('模型请求失败'));
    expect(n.state.isResponding, isFalse);
  });

  testWidgets('failed empty turn renders a clear, non-animated status', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBubble(
            message: DisplayMessage(
              id: 'empty-failed',
              role: 'assistant',
              content: '',
              failed: true,
            ),
            playfulWorkHints: true,
            theme: ThemeData(),
            workspacePath: '/fixture',
          ),
        ),
      ),
    );
    expect(find.text('执行失败'), findsOneWidget);
    expect(find.text('已停止'), findsNothing);
    expect(find.byType(ZWorkIndicator), findsNothing);
  });
}
