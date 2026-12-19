import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/workflow_report_reader.dart';
import 'package:zcode_app/core/relay/workspace_file_search.dart';

const route = WorkspaceSearchSelection(
  rootPath: '/fixture',
  identity: 'fixture-a',
  hostId: 'a',
  generation: 1,
);
const catalog = {
  'artifacts': [
    {
      'id': 'report',
      'kind': 'file',
      'version': 3,
      'versions': [
        {'version': 2, 'sourcePath': '/fixture/report.html'},
        {'version': 3, 'sourcePath': '/fixture/report.html'},
      ],
    },
  ],
};
final pin = WorkflowReportVersion.fromCatalog(
  sessionId: 'parent',
  runId: 'run',
  artifactId: 'report',
  version: 2,
  catalog: catalog,
)!;
Map<String, Object?> chunk(
  List<int> bytes,
  int total,
  int? next, [
  String mime = 'text/html; charset=utf-8',
]) => {
  'dataBase64': base64Encode(bytes),
  'mediaType': mime,
  'totalBytes': total,
  'nextOffset': next,
};

void main() {
  test('a missing catalog version cannot fall back to the newer version', () {
    expect(
      WorkflowReportVersion.fromCatalog(
        sessionId: 'parent',
        runId: 'run',
        artifactId: 'report',
        version: 1,
        catalog: catalog,
      ),
      isNull,
    );
    expect(pin.version, 2);
  });
  test(
    'read selected published version only, including UTF-8 across chunks',
    () async {
      final all = utf8.encode('<h1>报告</h1>');
      final offsets = <int>[];
      final reader = WorkflowReportReader((channel, method, list) async {
        expect(channel, 'zcode-agent');
        expect(method, 'conversationWorkflowRunArtifactReadV4');
        final p = list.single;
        expect(p.keys.toSet(), {
          'workspacePath',
          'workspaceIdentity',
          'sessionId',
          'runId',
          'artifactId',
          'version',
          'offset',
          'limit',
        });
        expect(p['workspaceIdentity'], 'fixture-a');
        expect(p['sessionId'], 'parent');
        expect(p['runId'], 'run');
        expect(p['artifactId'], 'report');
        expect(p['version'], 2);
        expect(p['limit'], 128 * 1024);
        final offset = p['offset'] as int;
        offsets.add(offset);
        return offset == 0
            ? chunk(all.sublist(0, 5), all.length, 5)
            : chunk(all.sublist(5), all.length, null);
      }, () => route);
      final r = await reader.read(route, pin);
      expect(offsets, [0, 5]);
      expect(r.status, WorkflowReportStatus.ready);
      expect(r.mediaType, 'text/html');
      expect(r.content, '<h1>报告</h1>');
    },
  );

  test(
    'pinned report bytes survive a newer publication and source deletion',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'zcode-report-fixture-',
      );
      addTearDown(() => root.delete(recursive: true));
      final a = [
        0xef, 0xbb, 0xbf, // Historical original carries a UTF-8 BOM.
        ...utf8.encode(
          '<h1>报告 A</h1>\r\n<details><summary>A</summary></details>',
        ),
      ];
      final b = utf8.encode('<h1>报告 B</h1>');
      final currentPath = File('${root.path}/workspace-report.html');
      await currentPath.writeAsBytes(b);
      final reader = WorkflowReportReader((channel, method, args) async {
        expect(channel, 'zcode-agent');
        expect(method, 'conversationWorkflowRunArtifactReadV4');
        expect(args.single.containsKey('sourcePath'), isFalse);
        expect(args.single['version'], 2);
        return chunk(a, a.length, null);
      }, () => route);
      final old = await reader.read(route, pin);
      expect(old.status, WorkflowReportStatus.ready);
      final bytes = old.originalBytes!;
      expect(() => bytes[0] = 0, throwsUnsupportedError);
      await currentPath.delete();
      final export = File('${root.path}/historical-report.html');
      await export.writeAsBytes(bytes);
      expect(await export.readAsBytes(), a);
      expect(old.content, startsWith('<h1>报告 A</h1>'));
      expect(utf8.encode(old.content!), isNot(a));
    },
  );

  test('route change drops delayed chunk without requesting more', () async {
    WorkspaceSearchSelection? scope = route;
    final wire = Completer<Object?>();
    var calls = 0;
    final reader = WorkflowReportReader((_, _, _) {
      calls++;
      return wire.future;
    }, () => scope);
    final pending = reader.read(route, pin);
    scope = const WorkspaceSearchSelection(
      rootPath: '/fixture',
      identity: 'fixture-b',
      hostId: 'b',
      generation: 2,
    );
    wire.complete(chunk([65], 2, 1));
    expect((await pending).status, WorkflowReportStatus.superseded);
    expect(calls, 1);
  });

  test(
    'unsupported report, oversize, stalled cursor and partial EOF are not displayed',
    () async {
      for (final (response, expected) in [
        ({'kind': 'unsupported'}, WorkflowReportStatus.unavailable),
        (
          chunk([], WorkflowReportReader.maxBytes + 1, null),
          WorkflowReportStatus.tooLarge,
        ),
        (chunk([], 1, 0), WorkflowReportStatus.invalid),
        (chunk([65], 2, null), WorkflowReportStatus.invalid),
        (
          chunk([65], 1, null, 'application/octet-stream'),
          WorkflowReportStatus.invalid,
        ),
        (chunk([0xff], 1, null), WorkflowReportStatus.invalid),
      ]) {
        final reader = WorkflowReportReader(
          (_, _, _) async => response,
          () => route,
        );
        final r = await reader.read(route, pin);
        expect(r.status, expected);
        expect(r.content, isNull);
        expect(r.originalBytes, isNull);
      }
    },
  );

  test(
    'changed length on later chunk fails closed instead of opening a partial report',
    () async {
      final reader = WorkflowReportReader(
        (_, _, args) async => args.single['offset'] == 0
            ? chunk([65], 2, 1)
            : chunk([66, 67], 3, null),
        () => route,
      );
      expect(
        (await reader.read(route, pin)).status,
        WorkflowReportStatus.invalid,
      );
    },
  );
}
