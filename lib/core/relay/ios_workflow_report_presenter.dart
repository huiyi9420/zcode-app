import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'report_file_session.dart';
import 'workflow_report_reader.dart';

enum HistoricalReportPresentation { closed, back, source, busy, stale }

/// Isolated adapter for an already validated HTML revision. The caller must
/// evaluate route and revision identity and keep this instance for the view.
final class IosWorkflowReportPresenter {
  IosWorkflowReportPresenter._(
    this._report,
    this._format,
    this._channel,
    this._temp,
  );

  static IosWorkflowReportPresenter? fromReport(
    WorkflowReportResult report, {
    MethodChannel channel = const MethodChannel('zcode/file_preview'),
    Future<Directory> Function() temp = getTemporaryDirectory,
  }) {
    final format = switch (report.mediaType) {
      'text/html' => ReportFileFormat.html,
      'text/markdown' || 'text/x-markdown' => ReportFileFormat.md,
      'text/plain' => ReportFileFormat.txt,
      _ => null,
    };
    final bytes = report.originalBytes;
    if (report.status != WorkflowReportStatus.ready ||
        format == null ||
        bytes == null ||
        bytes.isEmpty) {
      return null;
    }
    return IosWorkflowReportPresenter._(
      HistoricalHtmlFile(bytes),
      format,
      channel,
      temp,
    );
  }

  final HistoricalHtmlFile _report;
  final ReportFileFormat _format;
  final MethodChannel _channel;
  final Future<Directory> Function() _temp;

  String get source => _report.source;

  Future<HistoricalReportPresentation> show(
    ReportFileAction action,
    bool Function() isCurrentRevision,
  ) async {
    if (!isCurrentRevision()) return HistoricalReportPresentation.stale;
    if (action == ReportFileAction.preview &&
        _format != ReportFileFormat.html) {
      throw StateError('Only HTML has a native report preview');
    }
    String? native;
    final result = await _report.withLocalFile(
      action: action,
      format: _format,
      appTemp: await _temp(),
      isCurrentRevision: isCurrentRevision,
      present: (action, file) async {
        native = await _channel.invokeMethod<String>(
          action == ReportFileAction.preview ? 'openHtml' : 'shareFile',
          {'path': file.path},
        );
      },
    );
    if (result == ReportFileResult.stale || !isCurrentRevision()) {
      return HistoricalReportPresentation.stale;
    }
    if (result == ReportFileResult.busy)
      return HistoricalReportPresentation.busy;
    // The native share controller returns "closed" for success and cancel.
    // Preserve that distinction by never implying export succeeded here.
    return switch (native) {
      'source' when action == ReportFileAction.preview =>
        HistoricalReportPresentation.source,
      'back' when action == ReportFileAction.preview =>
        HistoricalReportPresentation.back,
      _ => HistoricalReportPresentation.closed,
    };
  }
}
