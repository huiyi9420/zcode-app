import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/workspace_file_search.dart';

const first = WorkspaceSearchSelection(
  rootPath: '/repo',
  identity: 'alpha',
  hostId: 'a',
  generation: 7,
);
const second = WorkspaceSearchSelection(
  rootPath: '/repo',
  identity: 'beta',
  hostId: 'b',
  generation: 8,
);
Map<String, Object> fixture([String relative = 'nested/deep/报告.html']) => {
  'relativePath': relative,
  'path': '/repo/$relative',
  'name': relative.split('/').last,
  'type': 'file',
};

void main() {
  test(
    'only one bounded desktop request; unopened nested result keeps path',
    () async {
      var calls = 0;
      final service = WorkspaceFileSearch((channel, method, args) async {
        calls++;
        expect(channel, 'file');
        expect(method, 'searchWorkspaceFiles');
        expect(args, [
          {
            'rootPath': '/repo',
            'workspaceIdentity': 'alpha',
            'query': '报告',
            'limit': 40,
          },
        ]);
        return {
          'raw': [fixture()],
        };
      }, () => first);
      final r = await service.search(first, ' 报告 ');
      expect(r.status, WorkspaceSearchStatus.ready);
      expect(r.hits.single.relativePath, 'nested/deep/报告.html');
      expect(calls, 1);
    },
  );

  test('same path on another host cannot receive stale results', () async {
    var route = first;
    final reply = Completer<Object?>();
    final service = WorkspaceFileSearch(
      (_, _, args) => args.single['workspaceIdentity'] == 'alpha'
          ? reply.future
          : Future.value([fixture('nested/new.html')]),
      () => route,
    );
    final old = service.search(first, 'old');
    route = second;
    final current = await service.search(second, 'new');
    reply.complete([fixture('nested/old.html')]);
    expect(current.hits.single.relativePath, 'nested/new.html');
    expect((await old).status, WorkspaceSearchStatus.superseded);
    expect(
      (await service.search(first, 'retry')).status,
      WorkspaceSearchStatus.unavailable,
    );
  });

  test('clearing invalidates pending result without querying again', () async {
    var calls = 0;
    final reply = Completer<Object?>();
    final service = WorkspaceFileSearch((_, _, _) {
      calls++;
      return reply.future;
    }, () => first);
    final pending = service.search(first, 'old');
    expect((await service.search(first, '')).hits, isEmpty);
    reply.complete([fixture()]);
    expect((await pending).status, WorkspaceSearchStatus.superseded);
    expect(calls, 1);
  });

  test('disconnected or unconfirmed route sends nothing', () async {
    var calls = 0;
    final service = WorkspaceFileSearch((_, _, _) async {
      calls++;
      return [];
    }, () => null);
    expect(
      (await service.search(first, 'report')).status,
      WorkspaceSearchStatus.unavailable,
    );
    expect(calls, 0);
  });

  test(
    'rejects malformed, outside-root, traversal and oversized replies',
    () async {
      for (final value in <Object>[
        {'status': 'unsupported'},
        [
          {...fixture(), 'path': '/else/nested/deep/报告.html'},
        ],
        [fixture('../secret')],
        List.filled(41, fixture()),
      ]) {
        final service = WorkspaceFileSearch(
          (_, _, _) async => value,
          () => first,
        );
        final r = await service.search(first, 'fixture');
        expect(r.status, WorkspaceSearchStatus.unavailable);
        expect(r.hits, isEmpty);
      }
    },
  );

  test('absent support differs from a legitimate empty match', () async {
    final empty = WorkspaceFileSearch((_, _, _) async => [], () => first);
    final failed = WorkspaceFileSearch(
      (_, _, _) async => throw StateError('not exposed'),
      () => first,
    );
    expect(
      (await empty.search(first, 'fixture')).status,
      WorkspaceSearchStatus.ready,
    );
    expect(
      (await failed.search(first, 'fixture')).status,
      WorkspaceSearchStatus.unavailable,
    );
  });
}
