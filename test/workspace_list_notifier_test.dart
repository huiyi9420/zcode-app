// WorkspaceListNotifier 在 3.16+ 桌面端形态下的行为。
//
// 3.16 起 bootstrap / workspace-list 只给活跃工作区、不含 tasks; 项目列表与全局
// 任务库要靠 window-project.readTree 补齐, 否则启动后只剩零星工作区甚至
// 「暂无可用工作区」。这段逻辑移植自上游 Android 版 (实测 3.16 ~ 3.17.2)。
//
// 中继用假实现: 只替换需要桥的 readTree 与就绪信号, 仓库与 notifier 走真实代码。
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/data/repositories/repositories.dart';
import 'package:zcode_app/providers/app_providers.dart';

/// 只返回默认草稿对话工作区、不含 tasks 的 bootstrap (3.17.2 实测形态)
Map<String, dynamic> _bootstrapWithDraftOnly() => {
  'zcode_type': 'bootstrap-response',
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
};

const _draftPath = '~/.zcode/workspace/draft-abc';
const _demoPath = '/Users/dev/demo/';

Map<String, dynamic> _tree() => {
  'projects': [
    {
      'id': 'p_demo',
      'name': 'demo',
      'roots': [
        {'rootPath': _demoPath},
      ],
      'hostId': 'local',
      'position': 1,
    },
    {
      'id': 'p_gone',
      'name': 'gone',
      'roots': [
        {'rootPath': '/Users/dev/gone'},
      ],
      'deleted': true,
    },
    // 没有 roots 的条目无法定位路径, 应被跳过
    {'id': 'p_orphan', 'name': 'orphan'},
  ],
  'tasks': [
    {
      'taskId': 't1',
      'workspacePath': '/Users/dev/demo',
      'title': 'Fix bug',
      'hostId': 'local',
      'projectId': 'p_demo',
      'displayStatus': 'idle',
    },
  ],
};

class _FakeRelay extends RelayClient {
  _FakeRelay({this.tree, this.treeError, Map<String, dynamic>? bootstrap})
    : bootstrapResponse = bootstrap ?? _bootstrapWithDraftOnly(),
      super(
        config: RelayConfig(
          wsUrl: 'ws://127.0.0.1:1/unused',
          deviceSid: 'd_DEVICE0123456789abcdefAB',
          mid: 'MID',
        ),
      );

  /// readTree 的返回; 与 [treeError] 同时为 null 表示本用例不该调到 readTree
  final Map<String, dynamic>? tree;
  final Object? treeError;
  final Map<String, dynamic> bootstrapResponse;
  final ready = StreamController<bool>.broadcast();
  final pushes = StreamController<Map<String, dynamic>>.broadcast();
  int readTreeCalls = 0;

  /// 模拟服务端推送 workspace-list-updated
  void pushUpdate(Map<String, dynamic> payload) => pushes.add(payload);

  @override
  Future<void> connect() async {}

  @override
  Future<Map<String, dynamic>> bootstrap() async => bootstrapResponse;

  @override
  Stream<bool> get onRpcReadyChange => ready.stream;

  @override
  Stream<Map<String, dynamic>> get onWorkspaceListUpdated => pushes.stream;

  @override
  Future<void> waitRpcReady(Duration timeout) async {}

  @override
  Future<Map<String, dynamic>> projectReadTree({
    bool includeDeleted = true,
    bool includeDeletedTasks = true,
  }) async {
    readTreeCalls++;
    if (treeError != null) throw treeError!;
    return tree!;
  }
}

Future<void> _until(bool Function() condition, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue, reason: '超时: $what');
}

/// 组装容器并执行 load(), 返回 (容器, 假中继)
Future<(ProviderContainer, _FakeRelay)> _load(_FakeRelay relay) async {
  final container = ProviderContainer(
    overrides: [
      relayClientProvider.overrideWithValue(relay),
      workspaceRepositoryProvider.overrideWithValue(WorkspaceRepository(relay)),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(relay.ready.close);
  addTearDown(relay.pushes.close);
  await container.read(workspaceListProvider.notifier).load();
  return (container, relay);
}

void main() {
  test('bootstrap 只有草稿工作区时: readTree 补齐项目与全局任务库', () async {
    final (container, relay) = await _load(_FakeRelay(tree: _tree()));
    await _until(() => container.read(allTasksProvider).isNotEmpty, '任务库没有拉到');

    final workspaces = container.read(workspaceListProvider).requireValue;
    expect(workspaces.map((w) => w.workspacePath).toList(), [_demoPath]);

    final demo = workspaces.first;
    expect(demo.name, 'demo');
    expect(demo.projectId, 'p_demo');
    expect(demo.hostId, 'local');
    expect(demo.position, 1);

    // 草稿不混入项目，但启动阶段仍借它开桥。
    final draft = container.read(workspaceListProvider.notifier).bridgeHost;
    expect(draft?.workspacePath, _draftPath);
    expect(draft?.isConversation, isTrue);

    final tasks = container.read(allTasksProvider);
    expect(tasks, hasLength(1));
    expect(tasks.single.id, 't1');
    expect(tasks.single.hostId, 'local', reason: 'bridge-open 切窗要用');
    expect(tasks.single.projectId, 'p_demo');
    expect(relay.readTreeCalls, 1);
  });

  test('bridge 就绪时重新拉取任务库 (启动阶段 bridge 未开, 靠这个补拉)', () async {
    final (container, relay) = await _load(_FakeRelay(tree: _tree()));
    await _until(() => relay.readTreeCalls == 1, '首次 readTree 没发生');

    relay.ready.add(true);

    await _until(() => relay.readTreeCalls == 2, '就绪后没有重新拉取');
    expect(
      container
          .read(workspaceListProvider)
          .requireValue
          .map((w) => w.workspacePath),
      [_demoPath],
    );
  });

  test('readTree 失败: 保持 bootstrap 给的列表, 不置错误', () async {
    final (container, relay) = await _load(
      _FakeRelay(treeError: StateError('rpc not ready')),
    );
    await _until(() => relay.readTreeCalls == 1, 'readTree 没被调用');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final value = container.read(workspaceListProvider);
    expect(value.hasError, isFalse);
    expect(value.requireValue, isEmpty);
    expect(
      container.read(workspaceListProvider.notifier).bridgeHost?.workspacePath,
      _draftPath,
    );
    expect(container.read(allTasksProvider), isEmpty);
  });

  test('bootstrap 一个工作区都没有 (桌面端没开任何工作区): 列表为空但不报错', () async {
    final relay = _FakeRelay(
      tree: _tree(),
      bootstrap: {
        'result': {'workspaces': <Object>[]},
      },
    );
    final (container, _) = await _load(relay);
    await _until(() => relay.readTreeCalls == 1, 'readTree 没被调用');

    // 没有 fallback, 只剩 readTree 的项目
    final workspaces = container.read(workspaceListProvider).requireValue;
    expect(workspaces.map((w) => w.workspacePath).toList(), [_demoPath]);
  });

  test('workspace-list-updated 推送: 先出推送里的列表, 再合并项目库', () async {
    final relay = _FakeRelay(tree: _tree());
    final (container, _) = await _load(relay);
    await _until(() => relay.readTreeCalls == 1, '首次 readTree 没发生');

    relay.pushUpdate({
      'zcode_type': 'workspace-list-updated',
      'result': {
        'workspaces': [
          {
            'workspacePath': '/Users/dev/second',
            'label': 'second',
            'kind': 'local',
          },
        ],
      },
    });
    await _until(
      () =>
          relay.readTreeCalls == 2 &&
          container.read(workspaceListProvider).requireValue.length == 2,
      '推送后没有刷新并合并任务库',
    );

    // readTree 的项目在前, 推送带来的活跃工作区追加在后
    final workspaces = container.read(workspaceListProvider).requireValue;
    expect(workspaces.map((w) => w.workspacePath).toList(), [
      _demoPath,
      '/Users/dev/second',
    ]);
  });
}
