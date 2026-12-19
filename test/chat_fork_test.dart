import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/providers/chat_provider.dart';

class _Relay extends Fake implements RelayClient {
  final pending = Completer<Map<String, dynamic>>();
  ({
    String type,
    String? session,
    String path,
    String? identity,
    Map<String, dynamic> payload,
    int? revision,
    String? epoch,
  })?
  call;

  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();

  @override
  Future<void> ensureBridgeOpen(
    String workspaceKey, {
    String? taskId,
    String? taskHostId,
    Map<String, dynamic>? project,
  }) => Completer<void>().future;

  @override
  Future<Map<String, dynamic>> sendConversationCommandV4({
    required String workspacePath,
    required String commandType,
    Map<String, dynamic> payload = const {},
    String? workspaceIdentity,
    String? sessionId,
    int? baseRevision,
    String? baseLogEpoch,
    Map<String, dynamic>? envelopeExtras,
    Map<String, dynamic>? outerExtras,
  }) {
    call = (
      type: commandType,
      session: sessionId,
      path: workspacePath,
      identity: workspaceIdentity,
      payload: payload,
      revision: baseRevision,
      epoch: baseLogEpoch,
    );
    expect(envelopeExtras, isNull);
    expect(outerExtras, isNull);
    return pending.future;
  }
}

void main() {
  const identity = '/fixture/identity';
  const target = (rowId: 10, entityId: 'assistant-fixture');
  late _Relay relay;
  late ChatNotifier notifier;
  setUp(() {
    relay = _Relay();
    notifier = ChatNotifier(
      relay,
      const ChatRef(
        workspacePath: '/fixture',
        workspaceIdentity: identity,
        taskId: 'source',
      ),
      preferredModelReader: () => null,
      preferredModelSetter: (_) {},
      mergeDiscovered: (_) {},
    );
  });
  tearDown(() => notifier.dispose());

  void snapshot(Object? availability) {
    notifier.debugHandleFrameForTest(
      V4Frame(
        topic: 'conversation/source',
        subscriptionId: 'subscription',
        fromSeq: 1,
        toSeq: 1,
        sentAt: DateTime(2026),
        payload: V4SnapshotPayload(
          V4ConversationSnapshot.fromJson({
            'sessionId': 'source',
            'logEpoch': 'epoch-A',
            'revision': 22,
            'seq': 1,
            'availability': availability,
            'rows': {
              'window': [
                {
                  'kind': 'assistantText',
                  'rowId': 10,
                  'turnId': 'turn-A',
                  'entityId': 'assistant-fixture',
                  'state': 'complete',
                  'text': '原回复',
                },
              ],
            },
          }),
        ),
      ),
    );
  }

  test(
    'permission absent or denied never sends; wrong assistant ID never sends',
    () async {
      for (final permission in [
        null,
        {
          'fork': {'allowed': false},
        },
      ]) {
        snapshot(permission);
        await expectLater(notifier.forkAssistant(target), throwsStateError);
        expect(relay.call, isNull);
      }
      snapshot({
        'fork': {'allowed': true},
      });
      await expectLater(
        notifier.forkAssistant((rowId: 10, entityId: 'other')),
        throwsStateError,
      );
      expect(relay.call, isNull);
    },
  );

  for (final status in ['accepted', 'duplicate']) {
    test(
      '$status returns a typed new session without changing source',
      () async {
        snapshot({
          'fork': {'allowed': true},
        });
        expect(notifier.state.messages.single.forkTarget, target);
        final result = notifier.forkAssistant(target);
        await expectLater(notifier.forkAssistant(target), throwsStateError);
        final call = relay.call!;
        expect(call.type, 'forkAssistant');
        expect(call.session, 'source');
        expect(call.path, '/fixture');
        expect(call.identity, identity);
        expect(call.payload, {
          'target': {'rowId': 10, 'entityId': 'assistant-fixture'},
        });
        expect(call.revision, 22);
        expect(call.epoch, 'epoch-A');
        relay.pending.complete({
          'status': status,
          'result': {'type': 'forkAssistant', 'sessionId': 'new-session'},
        });
        expect(await result, 'new-session');
        expect(notifier.state.messages.single.content, '原回复');
      },
    );
  }

  test('rejects missing, malformed, wrong-type or original session result', () {
    for (final result in [
      null,
      {'type': 'createSession', 'sessionId': 'new'},
      {'type': 'forkAssistant', 'sessionId': ' '},
      {'type': 'forkAssistant', 'sessionId': 'source'},
    ]) {
      expect(
        () => parseForkSessionResult({
          'status': 'accepted',
          'result': result,
        }, 'source'),
        throwsStateError,
      );
    }
    expect(
      () => parseForkSessionResult({
        'status': 'rejected',
        'result': {'type': 'forkAssistant', 'sessionId': 'new'},
      }, 'source'),
      throwsStateError,
    );
  });
}
