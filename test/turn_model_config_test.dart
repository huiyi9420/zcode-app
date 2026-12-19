import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/providers/chat_provider.dart';

class FixtureRelay extends Fake implements RelayClient {
  final existingInit = Completer<void>();
  final calls = <(String, Map<String, dynamic>)>[];
  Completer<Map<String, dynamic>>? switchReply;
  Completer<Map<String, dynamic>>? questionReply;
  Completer<String>? uploadReply;
  final catalog = <String, List<String>>{
    'a/model-a': ['medium', 'max'],
    'b/router/model-b': ['disabled', 'high'],
  };

  @override
  Future<Map<String, dynamic>> getModelSelectionView() async => {
    'providers': [
      for (final p in ['a', 'b'])
        {
          'providerId': p,
          'models': [
            for (final item in catalog.entries.where(
              (e) => e.key.startsWith('$p/'),
            ))
              {
                'modelId': item.key.substring(p.length + 1),
                'config': {
                  'optionSpecs': {
                    'reasoningLevel': {'values': item.value},
                  },
                },
              },
          ],
        },
    ],
  };
  @override
  Future<String> uploadAttachmentV4({
    required String workspacePath,
    String? workspaceIdentity,
    required String sessionId,
    required String fileName,
    required String mime,
    required Uint8List bytes,
  }) async => uploadReply?.future ?? Future.value('fixture-ref');

  Completer<Map<String, dynamic>>? stopReply;
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
  @override
  Future<void> ensureBridgeOpen(
    String key, {
    String? taskId,
    String? taskHostId,
    Map<String, dynamic>? project,
  }) => taskId == null ? Future.value() : existingInit.future;
  @override
  Future<Map<String, dynamic>> v4Handshake() async => {};
  @override
  Future<String> createSessionV4({
    required String workspacePath,
    String? workspaceIdentity,
    required String mode,
    String? projectId,
  }) async => 'draft-created';
  @override
  Future<Map<String, dynamic>> setSessionModel({
    required String workspacePath,
    String? workspaceIdentity,
    required String sessionId,
    required String model,
  }) async {
    fail("Legacy model-only write must not run");
    return {};
  }

  @override
  Future<Stream<V4Frame>> subscribeConversationV4({
    required String workspacePath,
    String? workspaceIdentity,
    required String sessionId,
    Map<String, dynamic>? base,
    String? visibility,
  }) async => const Stream.empty();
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
  }) async {
    calls.add((commandType, payload));
    if (commandType == 'resolveInteraction' && questionReply != null) {
      return questionReply!.future;
    }
    if (commandType == 'stop' && stopReply != null) {
      return stopReply!.future;
    }
    if (commandType == 'switchModelConfig' && switchReply != null) {
      final reply = switchReply!;
      switchReply = null;
      return reply.future;
    }
    return {'status': 'accepted'};
  }
}

class InlineQuestionChat extends ChatNotifier {
  InlineQuestionChat(FixtureRelay relay)
    : super(
        relay,
        const ChatRef(workspacePath: '/fixture', taskId: 'fixture'),
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      );
  void ask(String id) {
    state = state.copyWith(
      pendingQuestion: AskUserQuestion(
        callId: id,
        questions: const [QuestionItem(question: 'Synthetic choice')],
      ),
    );
  }
}

void main() {
  for (final ack in ['accepted', 'rejected', 'noop']) {
    test(
      'explicit inline skip sends text only after the expected ACK ($ack)',
      () async {
        final r = FixtureRelay()..questionReply = Completer();
        final cm = InlineQuestionChat(r)..ask('q1');
        addTearDown(cm.dispose);
        final sent = cm.sendMessageSkippingQuestion('my direction', 'q1');
        await Future<void>.delayed(Duration.zero);
        expect(r.calls.map((call) => call.$1), ['resolveInteraction']);
        expect(r.calls.single.$2, {
          'interactionId': 'q1',
          'answer': {'action': 'decline'},
        });
        expect(cm.state.pendingQuestion?.callId, 'q1');
        r.questionReply!.complete({'status': ack});
        expect(await sent, ack == 'accepted');
        if (ack == 'accepted') {
          expect(r.calls.map((call) => call.$1), [
            'resolveInteraction',
            'sendText',
          ]);
          expect(r.calls.last.$2['text'], 'my direction');
        } else {
          expect(r.calls, hasLength(1));
          expect(cm.state.pendingQuestion?.callId, 'q1');
        }
      },
    );
  }

  test(
    'question replacement prevents stale skip and prevents sending after a new question',
    () async {
      final r = FixtureRelay()..questionReply = Completer();
      final cm = InlineQuestionChat(r)..ask('q1');
      addTearDown(cm.dispose);
      expect(
        await cm.sendMessageSkippingQuestion('my direction', 'old'),
        isFalse,
      );
      expect(r.calls, isEmpty);
      final sent = cm.sendMessageSkippingQuestion('my direction', 'q1');
      await Future<void>.delayed(Duration.zero);
      cm.ask('q2');
      r.questionReply!.complete({'status': 'accepted'});
      expect(await sent, isFalse);
      expect(r.calls.map((call) => call.$1), ['resolveInteraction']);
      expect(cm.state.pendingQuestion?.callId, 'q2');
    },
  );

  V4Frame snapshot(String epoch, {String? question}) => V4Frame(
    topic: 'conversation/fixture',
    subscriptionId: epoch,
    fromSeq: 0,
    toSeq: 0,
    sentAt: DateTime(2026),
    payload: V4SnapshotPayload(
      V4ConversationSnapshot.fromJson({
        'sessionId': 'fixture',
        'logEpoch': epoch,
        'pendingInteractions': [
          if (question != null)
            {
              'interactionId': question,
              'kind': 'userInput',
              'payload': {
                'questions': [
                  {'question': 'Synthetic choice'},
                ],
              },
            },
          {
            'interactionId': 'unrelated-permission',
            'kind': 'permission',
            'payload': {'toolCallId': 'fixture-tool', 'toolName': 'Read'},
          },
        ],
      }),
    ),
  );

  for (final newerQuestion in [null, 'q2']) {
    test(
      'lost decline ACK never replays text (new question: $newerQuestion)',
      () async {
        final relay = FixtureRelay()..questionReply = Completer();
        final chat = InlineQuestionChat(relay)
          ..debugHandleFrameForTest(snapshot('old', question: 'q1'));
        addTearDown(chat.dispose);
        expect(chat.state.pendingQuestion?.callId, 'q1');
        final send = chat.sendMessageSkippingQuestion('preserved draft', 'q1');
        await Future<void>.delayed(Duration.zero);
        expect(relay.calls.map((call) => call.$1), ['resolveInteraction']);
        relay.questionReply!.completeError(
          TimeoutException('fixture ACK lost'),
        );
        expect(await send, isFalse);
        chat.debugHandleFrameForTest(
          snapshot('reconnected', question: newerQuestion),
        );
        await Future<void>.delayed(Duration.zero);
        expect(chat.state.pendingQuestion?.callId, newerQuestion);
        expect(chat.state.pendingPermissions.single.id, 'unrelated-permission');
        expect(relay.calls.map((call) => call.$1), ['resolveInteraction']);
        if (newerQuestion == null) {
          expect(await chat.sendMessage('preserved draft'), isTrue);
          expect(relay.calls.map((call) => call.$1), [
            'resolveInteraction',
            'sendText',
          ]);
          expect(relay.calls.last.$2['text'], 'preserved draft');
        } else {
          expect(
            await chat.sendMessageSkippingQuestion('preserved draft', 'q1'),
            isFalse,
          );
          expect(relay.calls.map((call) => call.$1), ['resolveInteraction']);
          expect(chat.state.pendingQuestion?.callId, newerQuestion);
        }
        expect(chat.state.pendingPermissions.single.id, 'unrelated-permission');
      },
    );
  }

  test(
    'late decline ACK across epochs cannot clear current question',
    () async {
      final relay = FixtureRelay()..questionReply = Completer();
      final chat = InlineQuestionChat(relay)
        ..debugHandleFrameForTest(snapshot('old', question: 'q1'));
      addTearDown(chat.dispose);
      final send = chat.sendMessageSkippingQuestion('preserved draft', 'q1');
      await Future<void>.delayed(Duration.zero);
      chat.debugHandleFrameForTest(snapshot('reconnected', question: 'q1'));
      relay.questionReply!.complete({'status': 'accepted'});
      expect(await send, isFalse);
      expect(chat.state.pendingQuestion?.callId, 'q1');
      expect(chat.state.pendingPermissions.single.id, 'unrelated-permission');
      expect(relay.calls.map((call) => call.$1), ['resolveInteraction']);
    },
  );

  late FixtureRelay relay;
  String? preferred;
  ChatNotifier model({bool draft = false}) {
    final n = ChatNotifier(
      relay,
      ChatRef(workspacePath: '/synthetic', taskId: draft ? null : 'session'),
      preferredModelReader: () => preferred,
      preferredModelSetter: (value) => preferred = value,
      mergeDiscovered: (_) {},
    );
    addTearDown(n.dispose);
    if (!draft) {
      n.debugHandleFrameForTest(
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
              'config': {
                'provider': 'a',
                'model': 'model-a',
                'thought': 'medium',
                'thoughtLevels': ['medium', 'max'],
              },
            }),
          ),
        ),
      );
    }
    return n;
  }

  setUp(() {
    relay = FixtureRelay();
    preferred = 'a/model-a';
  });

  Future<void> flushTasks() => Future<void>.delayed(Duration.zero);
  Map<String, dynamic> selection(String provider, String model, String level) =>
      {
        'providerId': provider,
        'modelId': model,
        'options': {'reasoningLevel': level},
      };
  void apply(ChatNotifier n, List<V4Delta> deltas) => n.debugHandleFrameForTest(
    V4Frame(
      topic: 'conversation/session',
      subscriptionId: 'sub',
      fromSeq: 0,
      toSeq: 0,
      sentAt: DateTime(2026),
      payload: V4DeltasPayload(deltas),
    ),
  );
  const b = 'b/router/model-b';

  test(
    'stop then target model/strength then Continue are serialized; old stop cannot hide it',
    () async {
      final n = model();
      apply(n, [
        const V4StateUpdated({
          'control': {'phase': 'running'},
        }),
        V4RowAppended(V4TurnHeaderRow(rowId: 1, turnId: 'old')),
      ]);
      final stopAck = relay.stopReply = Completer();
      final switchAck = relay.switchReply = Completer();
      final stop = n.stopResponding();
      final switching = n.setModel(b);
      final thinking = n.setThoughtLevel('disabled');
      final send = n.sendMessage('继续');
      await flushTasks();
      expect(relay.calls.map((c) => c.$1), ['stop']);
      stopAck.complete({'status': 'accepted'});
      await flushTasks();
      expect(relay.calls.last.$2, {
        'provider': 'b',
        'model': 'router/model-b',
        'thought': 'high',
      });
      expect(n.state.model, 'a/model-a');
      switchAck.complete({'status': 'accepted'});
      await Future.wait([stop, switching, thinking]);
      expect(await send, isTrue);
      expect(relay.calls.map((c) => c.$1), [
        'stop',
        'switchModelConfig',
        'switchModelConfig',
        'sendText',
      ]);
      expect(relay.calls[2].$2, {
        'provider': 'b',
        'model': 'router/model-b',
        'thought': 'disabled',
      });
      expect(
        relay.calls.last.$2['modelSelection'],
        selection('b', 'router/model-b', 'disabled'),
      );
      apply(n, [
        V4RowUpserted(
          V4TurnHeaderRow(
            rowId: 1,
            turnId: 'old',
            state: 'completedInterrupted',
          ),
        ),
        const V4StateUpdated({
          'control': {'phase': 'completedInterrupted'},
        }),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 650));
      expect(n.state.isResponding, isTrue);
      apply(n, [
        V4RowAppended(
          V4TurnHeaderRow(rowId: 3, turnId: 'new', state: 'failed'),
        ),
        const V4StateUpdated({
          'control': {'phase': 'error'},
        }),
      ]);
      expect(n.state.isResponding, isFalse);
      expect(n.state.remoteExecutionError, isNotNull);
    },
  );
  test(
    'a rejected switch does not persist a model or send under the wrong model; can retry',
    () async {
      final n = model();
      final reject = relay.switchReply = Completer();
      final switchModel = n.setModel(b);
      reject.complete({'status': 'rejected'});
      await switchModel;
      expect(preferred, 'a/model-a');
      expect(n.state.model, 'a/model-a');
      expect(await n.sendMessage('fixture'), isFalse);
      expect(relay.calls.map((c) => c.$1), ['switchModelConfig']);
      await n.setModel(b);
      expect(await n.sendMessage('fixture'), isTrue);
      expect(
        relay.calls.last.$2['modelSelection'],
        selection('b', 'router/model-b', 'high'),
      );
    },
  );
  test(
    'new session first send keeps explicitly chosen model and strength together',
    () async {
      final n = model(draft: true);
      await n.setModel(b);
      await n.setThoughtLevel('disabled');
      expect(relay.calls, isEmpty);
      expect(await n.sendMessage('fixture'), isTrue);
      expect(
        relay.calls.single.$2['modelSelection'],
        selection('b', 'router/model-b', 'disabled'),
      );
    },
  );
  test(
    'an existing or forked session keeps its own settings, including queue',
    () async {
      final n = model();
      preferred = b;
      apply(n, [
        const V4StateUpdated({
          'control': {'phase': 'running'},
        }),
      ]);
      expect(await n.sendMessage('queued'), isTrue);
      expect(
        relay.calls.single.$2['modelSelection'],
        selection('a', 'model-a', 'medium'),
      );
    },
  );
  test(
    'delayed attachment upload keeps the settings submitted with it',
    () async {
      final n = model();
      final upload = relay.uploadReply = Completer();
      final send = n.sendMessageWithAttachments('file', [
        PendingAttachment(
          fileName: 'x.png',
          mime: 'image/png',
          bytes: Uint8List.fromList([1]),
        ),
      ]);
      await flushTasks();
      final switching = n.setModel(b);
      await flushTasks();
      expect(relay.calls, isEmpty);
      upload.complete('uploaded-ref');
      expect((await send).$1, isTrue);
      await switching;
      expect(
        relay.calls.first.$2['modelSelection'],
        selection('a', 'model-a', 'medium'),
      );
      expect(
        (relay.calls.first.$2['attachments'] as List).single['ref'],
        'uploaded-ref',
      );
      expect(relay.calls.last.$2['model'], 'router/model-b');
    },
  );
  test('older config updates do not undo an accepted switch', () async {
    final n = model();
    final ack = relay.switchReply = Completer();
    final switching = n.setModel(b);
    ack.complete({'status': 'noop', 'revisionAtDecision': 10});
    await switching;
    apply(n, [
      const V4StateUpdated({
        'revision': 9,
        'config': {'provider': 'a', 'model': 'model-a', 'thought': 'medium'},
      }),
    ]);
    expect(n.state.model, b);
    expect(n.state.thoughtLevel, 'high');
  });
  test('stop without acknowledgement does not submit Continue', () async {
    final n = model();
    final reject = relay.stopReply = Completer();
    final stop = n.stopResponding();
    reject.complete({'status': 'rejected'});
    await stop;
    expect(await n.sendMessage('继续'), isFalse);
    expect(relay.calls.map((c) => c.$1), ['stop']);
  });
}
