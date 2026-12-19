import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/ios_workflow_report_presenter.dart';
import 'package:zcode_app/core/relay/report_file_session.dart';
import 'package:zcode_app/core/relay/workflow_report_reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('zcode/test/report');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'native bridge receives the exact pinned A file and cleans after closure',
    () async {
      final root = await Directory.systemTemp.createTemp('zcode-native-test-');
      addTearDown(() => root.delete(recursive: true));
      final bytes = Uint8List.fromList([239, 187, 191, ...utf8.encode('<p>A')]);
      final adapter = IosWorkflowReportPresenter.fromReport(
        (
          status: WorkflowReportStatus.ready,
          originalBytes: bytes,
          mediaType: 'text/html',
          content: '<p>A',
        ),
        channel: channel,
        temp: () async => root,
      )!;
      final observed = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        observed.add(call.method);
        final args = call.arguments as Map;
        expect(args.keys, ['path']);
        final file = File(args['path'] as String);
        expect(await file.readAsBytes(), bytes);
        return call.method == 'openHtml' ? 'source' : 'closed';
      });
      expect(
        await adapter.show(ReportFileAction.preview, () => true),
        HistoricalReportPresentation.source,
      );
      expect(adapter.source, '<p>A');
      expect(
        await adapter.show(ReportFileAction.share, () => true),
        HistoricalReportPresentation.closed,
      );
      expect(observed, ['openHtml', 'shareFile']);
      expect(await root.list().toList(), isEmpty);
    },
  );

  test(
    'native return from a previous workspace cannot switch the source view',
    () async {
      final root = await Directory.systemTemp.createTemp('zcode-native-stale-');
      addTearDown(() => root.delete(recursive: true));
      final bytes = Uint8List.fromList(utf8.encode('<p>A'));
      final adapter = IosWorkflowReportPresenter.fromReport(
        (
          status: WorkflowReportStatus.ready,
          originalBytes: bytes,
          mediaType: 'text/html',
          content: '<p>A',
        ),
        channel: channel,
        temp: () async => root,
      )!;
      final entered = Completer<void>();
      final native = Completer<String>();
      messenger.setMockMethodCallHandler(channel, (_) {
        entered.complete();
        return native.future;
      });
      var live = true;
      final future = adapter.show(ReportFileAction.preview, () => live);
      await entered.future;
      live = false;
      native.complete('source');
      expect(await future, HistoricalReportPresentation.stale);
      expect(await root.list().toList(), isEmpty);
    },
  );
}
