import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/report_file_session.dart';
import 'package:zcode_app/core/relay/workspace_search_state.dart';

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('report-test-');
  });
  tearDown(() => temp.delete(recursive: true));

  test(
    'preview, source, and share retain A after the live file became B',
    () async {
      final original = [0xef, 0xbb, 0xbf, ...utf8.encode('<h1>A</h1>\r\n')];
      final expected = [...original];
      final report = HistoricalHtmlFile(original);
      original.fillRange(0, original.length, 0);
      final current = File('${temp.path}/live.html');
      await current.writeAsString('B');
      Future<void> present(ReportFileAction action, File file) async {
        expect(file.parent.parent.path, temp.path);
        expect(await file.readAsBytes(), expected);
        if (action == ReportFileAction.preview) await current.delete();
      }

      for (final action in ReportFileAction.values) {
        expect(
          await report.withLocalFile(
            action: action,
            appTemp: temp,
            isCurrentRevision: () => true,
            present: present,
          ),
          ReportFileResult.presented,
        );
      }
      expect(report.source, '<h1>A</h1>\r\n');
      expect(await temp.list().toList(), isEmpty);
    },
  );

  test(
    'native cancellation keeps original until dismissal, then permits retry',
    () async {
      final started = Completer<File>();
      final dismissed = Completer<void>();
      final report = HistoricalHtmlFile(utf8.encode('<p>A'));
      Future<ReportFileResult> open(
        Future<void> Function(ReportFileAction, File) fn,
      ) => report.withLocalFile(
        action: ReportFileAction.share,
        appTemp: temp,
        isCurrentRevision: () => true,
        present: fn,
      );
      final pending = open((_, file) {
        started.complete(file);
        return dismissed.future;
      });
      final file = await started.future;
      expect(await file.exists(), isTrue);
      expect(
        await open((_, _) async => fail('opened twice')),
        ReportFileResult.busy,
      );
      dismissed.complete();
      expect(await pending, ReportFileResult.presented);
      expect(await file.exists(), isFalse);
      expect(
        await open(
          (_, next) async => expect(await next.readAsString(), '<p>A'),
        ),
        ReportFileResult.presented,
      );
    },
  );

  test(
    'route turns stale before presentation, or native throws: remove files',
    () async {
      final report = HistoricalHtmlFile(utf8.encode('<p>A'));
      var checks = 0;
      expect(
        await report.withLocalFile(
          action: ReportFileAction.preview,
          appTemp: temp,
          isCurrentRevision: () => ++checks == 1,
          present: (_, _) async => fail('stale revision presented'),
        ),
        ReportFileResult.stale,
      );
      await expectLater(
        report.withLocalFile(
          action: ReportFileAction.preview,
          appTemp: temp,
          isCurrentRevision: () => true,
          present: (_, _) async =>
              throw StateError('fixture presentation failed'),
        ),
        throwsStateError,
      );
      expect(await temp.list().toList(), isEmpty);
    },
  );

  test('typing debounces; old request cannot replace new results', () async {
    final old = Completer<List<String>?>();
    final newResult = Completer<List<String>?>();
    final began = Completer<void>();
    final finished = Completer<void>();
    final calls = <String>[];
    final views = <SearchView>[];
    var current = true;
    final ctrl = WorkspaceSearchState(
      delay: Duration.zero,
      isCurrentRoute: () => current,
      onChange: (v) {
        views.add(v);
        if (v.phase == SearchPhase.results) finished.complete();
      },
      search: (query) {
        calls.add(query);
        if (query == 'old') {
          began.complete();
          return old.future;
        }
        return newResult.future;
      },
    );
    addTearDown(ctrl.dispose);
    ctrl.setQuery('debounced');
    ctrl.setQuery('old');
    await began.future;
    ctrl.setQuery(' new ');
    newResult.complete(['unopened/folder/report.html']);
    await finished.future;
    old.complete(['old.html']);
    await Future<void>.delayed(Duration.zero);
    expect(calls, ['old', 'new']);
    expect(views.last.paths, ['unopened/folder/report.html']);
    current = false;
    ctrl.invalidate();
    expect(views.last.phase, SearchPhase.tree);
  });

  test(
    'empty, unsupported and connection failure are distinct states',
    () async {
      for (final (behavior, phase) in [
        (0, SearchPhase.empty),
        (1, SearchPhase.loadedOnly),
        (2, SearchPhase.unavailable),
      ]) {
        final done = Completer<SearchView>();
        final ctrl = WorkspaceSearchState(
          delay: Duration.zero,
          search: (_) async => switch (behavior) {
            0 => [],
            1 => null,
            _ => throw StateError('fixture disconnect'),
          },
          isCurrentRoute: () => true,
          onChange: (v) {
            if (v.phase != SearchPhase.waiting) done.complete(v);
          },
        );
        ctrl.setQuery('fixture');
        expect((await done.future).phase, phase);
        ctrl.dispose();
      }
    },
  );
  test('host switch discards late results from a former workspace', () async {
    final wire = Completer<List<String>?>();
    final began = Completer<void>();
    final views = <SearchView>[];
    var current = true;
    final ctrl = WorkspaceSearchState(
      delay: Duration.zero,
      isCurrentRoute: () => current,
      onChange: views.add,
      search: (_) {
        began.complete();
        return wire.future;
      },
    );
    addTearDown(ctrl.dispose);
    ctrl.setQuery('report');
    await began.future;
    current = false;
    ctrl.invalidate();
    wire.complete(['different-host.html']);
    await Future<void>.delayed(Duration.zero);
    expect(views.map((v) => v.phase), [SearchPhase.waiting, SearchPhase.tree]);
  });

  test('invalid bytes and oversized HTML never get a local copy', () {
    expect(() => HistoricalHtmlFile([256]), throwsFormatException);
    expect(() => HistoricalHtmlFile([0xff]), throwsFormatException);
    expect(
      () =>
          HistoricalHtmlFile(List.filled(HistoricalHtmlFile.maxBytes + 1, 65)),
      throwsFormatException,
    );
  });
}
