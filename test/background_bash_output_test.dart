import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/background_bash_output.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/providers/chat_provider.dart';

class _FixtureRelay extends Fake implements RelayClient {
  int calls = 0;
  final ready = Completer<void>();
  final output = Completer<BackgroundBashOutput>();
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
  @override
  Future<void> ensureBridgeOpen(
    String key, {
    String? taskId,
    String? taskHostId,
    Map<String, dynamic>? project,
  }) => ready.future;
  @override
  Future<BackgroundBashOutput> backgroundBashOutputV4({
    required String workspacePath,
    String? workspaceIdentity,
    required String sessionId,
    required String hostId,
    required String workId,
  }) {
    calls++;
    expect(
      (workspacePath, workspaceIdentity, sessionId, hostId, workId),
      ('/fixture', 'workspace-identity', 'session', 'host-a', 'work'),
    );
    return output.future;
  }
}

void main() {
  test(
    'wire payload is bounded plain text; wrong ids and paths are ignored',
    () {
      final raw = {
        'kind': 'output',
        'workId': 'work',
        'output': '\x1b[32mOK\x1b[0m\n',
        'outputPath': '/never/read',
      };
      final good = BackgroundBashOutput.fromWire(raw, 'work');
      expect(good.state, BashOutputState.ready);
      expect(good.text, 'OK\n');
      expect(good.truncated, false);
      expect(
        BackgroundBashOutput.fromWire(raw, 'other').state,
        BashOutputState.unavailable,
      );
      final capped = BackgroundBashOutput.fromWire({
        ...raw,
        'output': '${'a' * 8191}🐉hidden',
      }, 'work');
      expect(capped.truncated, true);
      expect(capped.text.length, 8191);
      expect(capped.text, isNot(contains('hidden')));
      expect(
        BackgroundBashOutput.fromWire({
          'kind': 'unsupported',
          'workId': 'work',
        }, 'work').state,
        BashOutputState.unsupported,
      );
    },
  );
  test(
    'allows only an observed Bash work on the owning session and drops stale output',
    () async {
      final relay = _FixtureRelay();
      String? host;
      final chat = ChatNotifier(
        relay,
        const ChatRef(
          taskId: 'session',
          workspacePath: '/fixture',
          workspaceIdentity: 'workspace-identity',
        ),
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
        taskHostIdReader: (_) => host,
      );
      addTearDown(chat.dispose);
      chat.debugHandleFrameForTest(
        V4Frame(
          topic: 'conversation/session',
          subscriptionId: 'sub',
          fromSeq: 0,
          toSeq: 1,
          sentAt: DateTime(2026),
          payload: V4SnapshotPayload(
            V4ConversationSnapshot.fromJson({
              'sessionId': 'session',
              'logEpoch': 'epoch',
              'backgroundWorks': [
                {'workId': 'work', 'kind': 'bash'},
                {'workId': 'agent', 'kind': 'subagent'},
              ],
            }),
          ),
        ),
      );
      expect(
        (await chat.loadBackgroundBashOutput('work')).state,
        BashOutputState.unavailable,
      );
      host = 'host-a';
      expect(
        (await chat.loadBackgroundBashOutput('agent')).state,
        BashOutputState.unavailable,
      );
      expect(
        (await chat.loadBackgroundBashOutput('unseen')).state,
        BashOutputState.unavailable,
      );
      expect(relay.calls, 0);
      final pending = chat.loadBackgroundBashOutput('work');
      expect(relay.calls, 1);
      host = 'host-b';
      relay.output.complete(
        const BackgroundBashOutput(
          BashOutputState.ready,
          text: 'must not appear',
        ),
      );
      expect((await pending).state, BashOutputState.unavailable);
    },
  );
}
