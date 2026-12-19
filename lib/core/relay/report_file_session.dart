import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

enum ReportFileFormat { html, md, txt }

enum ReportFileAction { preview, share }

enum ReportFileResult { presented, busy, stale }

/// A read-only report revision. The transport must first verify the pinned
/// route/version and bounded chunks; no working-tree path enters this class.
final class HistoricalHtmlFile {
  HistoricalHtmlFile(List<int> validatedBytes)
    : _bytes = _copyValidated(validatedBytes) {
    _source = utf8.decode(_bytes);
  }

  static const maxBytes = 2 * 1024 * 1024;
  static Uint8List _copyValidated(List<int> bytes) {
    if (bytes.isEmpty ||
        bytes.length > maxBytes ||
        bytes.any((value) => value < 0 || value > 255)) {
      throw const FormatException('Unsupported report bytes');
    }
    return Uint8List.fromList(bytes).asUnmodifiableView();
  }

  final Uint8List _bytes;
  late final String _source;
  String get source => _source;

  bool _busy = false;

  /// Adapter must await actual native dismissal/share completion, not
  /// merely dispatching the presentation. "presented" never means shared.
  Future<ReportFileResult> withLocalFile({
    required ReportFileAction action,
    required Directory appTemp,
    ReportFileFormat format = ReportFileFormat.html,
    required bool Function() isCurrentRevision,
    required Future<void> Function(ReportFileAction, File) present,
  }) async {
    if (!isCurrentRevision()) return ReportFileResult.stale;
    if (_busy) return ReportFileResult.busy;
    _busy = true;
    Directory? dir;
    try {
      dir = await appTemp.createTemp('zcode-preview-');
      final file = File('${dir.path}/工作流报告.${format.name}');
      await file.writeAsBytes(_bytes, flush: true);
      if (!isCurrentRevision()) return ReportFileResult.stale;
      await present(action, file);
      return ReportFileResult.presented;
    } finally {
      try {
        await dir?.delete(recursive: true);
      } finally {
        _busy = false;
      }
    }
  }
}
