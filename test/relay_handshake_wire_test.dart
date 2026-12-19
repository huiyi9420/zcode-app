// 握手 / 心跳 / bootstrap 的线级行为 — 用本地模拟 ws2 中继驱动真实的 RelayClient。
//
// 账号链路没有可用凭据做端到端验证, 线上形态只能对照上游 Android 版的实测代码。
// 这里在真实 WebSocket 上固定住三件事:
// 1. 连接 URL 带 token 与 mid, 升级请求带 Origin;
// 2. auth_init 不带 role (旧链路才带);
// 3. pair_status_query 带 device_sid (曾按桌面端「设备角色」的 schema 误删)。
// 另外覆盖握手失败后不重连、waiting 的两种结局、bootstrap 走 data 帧。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_auth_error.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_protocol.dart';
import 'package:zcode_app/core/relay/rpc_codec.dart';
import 'package:zcode_app/data/models/workspace.dart';

const _sid = 'd_DEVICE0123456789abcdefAB';
const _mid = 'MID-DESKTOP-0001';

/// 本地模拟 ws2 中继: 记录升级请求与收到的每一帧, 回复方式由用例决定。
class _MockRelay {
  late HttpServer _server;
  final frames = <Map<String, dynamic>>[];
  final upgrades = <Uri>[];
  final upgradeHeaders = <String, String>{};
  final sockets = <WebSocket>[];

  static Future<_MockRelay> start(
    FutureOr<void> Function(WebSocket ws, Map<String, dynamic> frame) onFrame,
  ) async {
    final relay = _MockRelay();
    relay._server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    relay._server.listen((req) async {
      relay.upgrades.add(req.uri);
      relay.upgradeHeaders['origin'] = req.headers.value('origin') ?? '';
      relay.upgradeHeaders['user-agent'] =
          req.headers.value('user-agent') ?? '';
      final ws = await WebSocketTransformer.upgrade(req);
      relay.sockets.add(ws);
      ws.listen(
        (raw) async {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          relay.frames.add(frame);
          await onFrame(ws, frame);
        },
        onError: (_) {},
        onDone: () => relay.sockets.remove(ws),
      );
    });
    return relay;
  }

  String get wsUrl => 'ws://127.0.0.1:${_server.port}/api/v1/remote/ws2';

  Future<void> close() async {
    for (final ws in sockets) {
      await ws.close();
    }
    await _server.close(force: true);
  }
}

RelayClient _newClient(
  _MockRelay relay, {
  Duration handshakeTimeout = const Duration(seconds: 5),
}) {
  return RelayClient(
    config: RelayConfig(
      wsUrl: relay.wsUrl,
      deviceSid: _sid,
      mid: _mid,
      deviceName: 'my-desktop',
      appVersion: '4.2.0',
      jwtProvider: () async => 'fake-jwt',
      terminalTokenFetcher: (_) async => 'terminal-ticket',
    ),
    handshakeTimeout: handshakeTimeout,
  );
}

Map<String, dynamic> _ack(String pairStatus, {String sid = _sid}) => {
  'type': 'auth_ack',
  'device_sid': sid,
  'terminal_sid': 't_TERMINAL01',
  'pair_status': pairStatus,
  'server_ts': 1700000000,
};

void _send(WebSocket ws, Map<String, dynamic> frame) {
  // 用例失败提前收尾时连接可能已关; 这里不重复抛错淹没真正的失败原因
  try {
    ws.add(jsonEncode(frame));
  } on StateError {
    // StreamSink is closed
  }
}

/// 等到客户端把连接关掉 (服务端收到 close 帧)
Future<void> _waitForSockets(_MockRelay relay, int count) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (relay.sockets.length != count && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// 等服务端收到指定类型的一帧 (发送是异步到达的, 断言前要等)
Future<Map<String, dynamic>> _waitForFrame(
  _MockRelay relay,
  String type,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (DateTime.now().isBefore(deadline)) {
    for (final frame in relay.frames) {
      if (frame['type'] == type) return frame;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('服务端没有收到 $type 帧; 已收到: ${relay.frames.map((f) => f['type']).toList()}');
}

void main() {
  group('握手', () {
    test('URL 带 token 与 mid, 请求头带 Origin, auth_init 不带 role', () async {
      final relay = await _MockRelay.start(
        (ws, frame) => _send(ws, _ack('matched')),
      );
      final client = _newClient(relay);
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });

      await client.connect();

      expect(client.state, RelayConnectionState.ready);
      final uri = relay.upgrades.single;
      expect(uri.path, '/api/v1/remote/ws2');
      expect(uri.queryParameters['token'], 'terminal-ticket');
      expect(uri.queryParameters['mid'], _mid);
      expect(relay.upgradeHeaders['origin'], 'https://zcode.z.ai');

      final init = relay.frames.single;
      expect(init['type'], 'auth_init');
      expect(init['device_sid'], _sid);
      expect(init['meta'], {
        'platform': 'web',
        'version': '4.2.0',
        'name': 'my-desktop',
      });
      expect(init['client_ts'], isA<int>());
      expect(init.containsKey('role'), isFalse);
    });

    test('pair_status=waiting: 超时后以 PAIR_TIMEOUT 结束, 不重连', () async {
      final relay = await _MockRelay.start(
        (ws, frame) => _send(ws, _ack('waiting')),
      );
      final client = _newClient(
        relay,
        handshakeTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });

      await expectLater(
        client.connect(),
        throwsA(
          isA<RelayAuthException>().having(
            (e) => e.code,
            'code',
            'PAIR_TIMEOUT',
          ),
        ),
      );
      expect(client.state, RelayConnectionState.error);
      await _waitForSockets(relay, 0);
      expect(relay.sockets, isEmpty, reason: '握手失败后客户端应关闭连接');
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(relay.upgrades.length, 1, reason: '同一份凭据重连无意义, 不应重试');
    });

    test('pair_status=waiting → 之后收到 matched: 握手完成', () async {
      final relay = await _MockRelay.start((ws, frame) async {
        _send(ws, _ack('waiting'));
        // 桌面端稍后上线, 服务端推送配对结果
        await Future<void>.delayed(const Duration(milliseconds: 150));
        _send(ws, {
          'type': 'pair_status_ack',
          'pair_status': 'matched',
          'server_ts': 1700000001,
        });
      });
      final client = _newClient(relay);
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });

      await client.connect();
      expect(client.state, RelayConnectionState.ready);
    });

    test('服务端没有回应: 超时后以 TIMEOUT 结束', () async {
      final relay = await _MockRelay.start((ws, frame) {});
      final client = _newClient(
        relay,
        handshakeTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });

      // 服务端一言不发属于「没响应」而非「明确拒绝」: 这里抛的是超时, 归一化后
      // 才是 TIMEOUT (见 asHandshakeFailure, 启动页据此给出「服务器没有响应」)
      final error = await client.connect().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      expect(error, isA<TimeoutException>());
      final normalized = asHandshakeFailure(error);
      expect(normalized?.code, 'TIMEOUT');
      expect(client.state, RelayConnectionState.error);
    });
  });

  group('握手被拒', () {
    test('error 帧 AUTH_FAILED: 立刻以对应原因结束, 关连接, 不重连', () async {
      final relay = await _MockRelay.start(
        (ws, frame) => _send(ws, {
          'type': 'error',
          'code': 'AUTH_FAILED',
          'message': 'device not owned by this account',
        }),
      );
      final client = _newClient(relay);
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });
      final states = <RelayConnectionState>[];
      final watchdog = client.onStateChange.listen(states.add);

      final stopwatch = Stopwatch()..start();
      await expectLater(
        client.connect(),
        throwsA(
          isA<RelayAuthException>().having(
            (e) => e.code,
            'code',
            'AUTH_FAILED',
          ),
        ),
      );
      expect(
        stopwatch.elapsed,
        lessThan(const Duration(seconds: 3)),
        reason: '收到拒绝就该立刻结束, 而不是等到握手超时',
      );
      expect(client.state, RelayConnectionState.error);
      await _waitForSockets(relay, 0);
      expect(relay.sockets, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(relay.upgrades.length, 1, reason: '被明确拒绝后不应自动重连');
      expect(
        states.where((s) => s == RelayConnectionState.reconnecting),
        isEmpty,
        reason: '被明确拒绝后不应进入重连状态',
      );
      await watchdog.cancel();
    });

    test('DEVICE_OFFLINE 映射为「桌面端不在线」对应的错误码', () async {
      final relay = await _MockRelay.start(
        (ws, frame) => _send(ws, {'type': 'error', 'code': 'DEVICE_OFFLINE'}),
      );
      final client = _newClient(relay);
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });

      await expectLater(
        client.connect(),
        throwsA(
          isA<RelayAuthException>().having(
            (e) => e.code,
            'code',
            'DEVICE_OFFLINE',
          ),
        ),
      );
    });
  });

  group('auth_ack 的归属校验', () {
    test('device_sid 不是自己请求的那台: 忽略, 继续等正确的 ack', () async {
      final relay = await _MockRelay.start((ws, frame) async {
        _send(ws, _ack('matched', sid: 'd_SOMEONE_ELSE_0000000000'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        _send(ws, _ack('matched'));
      });
      final client = _newClient(relay);
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });

      final stopwatch = Stopwatch()..start();
      await client.connect();
      expect(
        stopwatch.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 180)),
        reason: '错误的 ack 不能让握手提前完成',
      );
      expect(client.state, RelayConnectionState.ready);
    });
  });

  group('心跳', () {
    test('pair_status_query 带 device_sid; 应答不会打乱已完成的握手', () async {
      final relay = await _MockRelay.start((ws, frame) async {
        if (frame['type'] == 'auth_init') _send(ws, _ack('matched'));
        if (frame['type'] == 'pair_status_query') {
          _send(ws, {
            'type': 'pair_status_ack',
            'pair_status': 'matched',
            'server_ts': 1700000002,
          });
        }
      });
      final client = _newClient(relay);
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });
      await client.connect();

      await client.onNetworkRestored(); // 连接健在时只发一帧探活

      final query = await _waitForFrame(relay, 'pair_status_query');
      expect(query['device_sid'], _sid);
      expect(query['client_ts'], isA<int>());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(client.state, RelayConnectionState.ready);
      expect(relay.sockets, hasLength(1));
      expect(relay.upgrades.length, 1, reason: '探活不应触发重连');
    });
  });

  test('切网多次回调只发一次探活并等待回执', () async {
    WebSocket? probeSocket;
    final relay = await _MockRelay.start((ws, frame) {
      if (frame['type'] == 'auth_init') _send(ws, _ack('matched'));
      if (frame['type'] == 'pair_status_query') probeSocket = ws;
    });
    final client = _newClient(relay);
    addTearDown(() async {
      await client.disconnect();
      await relay.close();
    });
    await client.connect();
    var finished = false;
    final probe = client.onNetworkRestored().then((_) => finished = true);
    await _waitForFrame(relay, 'pair_status_query');
    expect(finished, isFalse);
    await client.onNetworkRestored();
    expect(
      relay.frames.where((f) => f['type'] == 'pair_status_query'),
      hasLength(1),
    );
    _send(probeSocket!, {'type': 'pair_status_ack', 'pair_status': 'matched'});
    await probe;
    expect(relay.upgrades, hasLength(1));
    expect(client.state, RelayConnectionState.ready);
  });

  group('握手之后', () {
    test(
      'file search ignores stale and unattributed responses without logging payloads',
      () async {
        void sendRpc(
          WebSocket ws,
          List<int> header,
          Object? body, {
          String? relaySession,
          int? generation,
        }) {
          final bytes = <int>[];
          RpcCodec.serialize(bytes, header);
          RpcCodec.serialize(bytes, body);
          _send(ws, {
            'type': 'data',
            'payload': {
              'zcode_type': 'rpc-frame',
              if (relaySession != null) 'bridgeSessionId': relaySession,
              if (generation != null) 'bridgeGeneration': generation,
              'dataBase64': base64Encode(bytes),
            },
          });
        }

        final log = <String>[];
        final relay = await _MockRelay.start((ws, frame) {
          if (frame['type'] == 'auth_init') {
            _send(ws, _ack('matched'));
            return;
          }
          if (frame['type'] != 'data') return;
          final payload = frame['payload'] as Map<String, dynamic>;
          if (payload['zcode_type'] == 'workspace-bridge-open') {
            _send(ws, {
              'type': 'data',
              'payload': {
                'zcode_type': 'workspace-bridge-ready',
                'requestId': payload['requestId'],
              },
            });
            sendRpc(
              ws,
              [RpcCodec.typeInit],
              null,
              relaySession: payload['bridgeSessionId'] as String,
              generation: payload['bridgeGeneration'] as int,
            );
          } else if (payload['zcode_type'] == 'rpc-frame') {
            final request = RpcCodec.decode(
              base64Decode(payload['dataBase64'] as String),
            );
            expect(request.channel, 'file');
            expect(request.methodOrEvent, 'searchWorkspaceFiles');
            final header = [RpcCodec.typeOk, request.id as int];
            List<Map<String, String>> files(String name) => [
              {
                'name': name,
                'path': '/synthetic-private-root/$name',
                'relativePath': name,
                'type': 'file',
              },
            ];
            sendRpc(
              ws,
              header,
              files('stale-file.txt'),
              relaySession: 'old-bridge',
            );
            sendRpc(ws, header, files('unattributed-file.txt'));
            sendRpc(
              ws,
              header,
              files('current-private-result.txt'),
              relaySession: payload['bridgeSessionId'] as String,
              generation: payload['bridgeGeneration'] as int,
            );
          }
        });
        final client = RelayClient(
          config: _newClient(relay).config,
          logger: (_, message) => log.add(message),
        );
        addTearDown(() async {
          await client.disconnect();
          await relay.close();
        });
        await client.connect();
        await client.openWorkspaceBridge(
          'registered-identity',
          taskId: 's-test',
          taskHostId: 'local',
        );
        final selected = client.confirmedFileSearchRoute(
          rootPath: '/synthetic-private-root',
          identity: 'registered-identity',
          hostId: 'local',
        );
        expect(selected, isNotNull);
        final result = await client.searchConfirmedWorkspaceFiles(
          selected!,
          'private-query',
        );
        expect(result.hits.single.relativePath, 'current-private-result.txt');
        expect(log.join(' '), isNot(contains('synthetic-private-root')));
        expect(log.join(' '), isNot(contains('private-query')));
        expect(log.join(' '), isNot(contains('current-private-result.txt')));
      },
    );

    test('bootstrap 走 data 帧, 按 requestId 配对, 结果能解析成工作区', () async {
      final relay = await _MockRelay.start((ws, frame) {
        switch (frame['type']) {
          case 'auth_init':
            _send(ws, _ack('matched'));
          case 'data':
            final payload = frame['payload'] as Map<String, dynamic>;
            expect(payload['zcode_type'], 'bootstrap-request');
            _send(ws, {
              'type': 'data',
              'payload': {
                'zcode_type': 'bootstrap-response',
                'requestId': payload['requestId'],
                // 3.17.2 实测形态: 只返回默认的草稿对话工作区, 不含 tasks
                'result': {
                  'workspaces': [
                    {
                      'workspacePath': '~/.zcode/workspace/draft-abc',
                      'label': '对话',
                      'workspacePurpose': 'conversation',
                      'kind': 'local',
                    },
                  ],
                },
              },
              'server_ts': 1700000003,
            });
        }
      });
      final client = _newClient(relay);
      addTearDown(() async {
        await client.disconnect();
        await relay.close();
      });
      await client.connect();

      final resp = await client.bootstrap();
      expect(Workspace.parseList(resp), isEmpty, reason: '项目列表不掺入草稿');
      final workspaces = Workspace.parseActiveList(resp);
      expect(workspaces, hasLength(1));
      expect(Workspace.bridgeHostOf(workspaces), workspaces.single);
      expect(workspaces.single.workspacePath, '~/.zcode/workspace/draft-abc');
      expect(workspaces.single.isConversation, isTrue);
      final dataFrame = relay.frames[1];
      expect(dataFrame['payload']['zcode_type'], 'bootstrap-request');
      expect(dataFrame['client_ts'], isA<int>());
    });
  });
}
