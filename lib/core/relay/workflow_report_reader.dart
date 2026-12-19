import 'dart:convert';
import 'dart:typed_data';

import 'workspace_file_search.dart'
    show WorkspaceSearchCall, WorkspaceSearchSelection;

/// The concrete report version selected from this run's authorized catalog.
/// No on-disk source path, store URI, or latest-version lookup is accepted.
class WorkflowReportVersion {
  const WorkflowReportVersion._({
    required this.sessionId,
    required this.runId,
    required this.artifactId,
    required this.version,
  });

  final String sessionId;
  final String runId;
  final String artifactId;
  final int version;

  /// Catalog must be read for these exact parent-session and run IDs.
  static WorkflowReportVersion? fromCatalog({
    required String sessionId,
    required String runId,
    required String artifactId,
    required int version,
    required Object? catalog,
  }) {
    if (version < 1 ||
        version > 16 ||
        sessionId.isEmpty ||
        sessionId.length > 512 ||
        runId.isEmpty ||
        runId.length > 512 ||
        artifactId.isEmpty ||
        artifactId.length > 64 ||
        catalog is! Map ||
        catalog['artifacts'] is! List)
      return null;
    final items = (catalog['artifacts'] as List)
        .whereType<Map>()
        .where((item) => item['id'] == artifactId)
        .take(2)
        .toList();
    if (items.length != 1) return null;
    final item = items.single;
    final kind = item['kind'];
    final versions = item['versions'];
    if ((kind != 'file' && kind != 'markdown') ||
        versions is! List ||
        versions
                .whereType<Map>()
                .where(
                  (row) => row['version'] is int && row['version'] == version,
                )
                .take(2)
                .length !=
            1)
      return null;
    return WorkflowReportVersion._(
      sessionId: sessionId,
      runId: runId,
      artifactId: artifactId,
      version: version,
    );
  }
}

enum WorkflowReportStatus { ready, unavailable, tooLarge, invalid, superseded }

typedef WorkflowReportResult = ({
  WorkflowReportStatus status,
  String? content,
  String? mediaType,
  Uint8List? originalBytes,
});

/// Offline contract for the versioned desktop report reader; not connected
/// to the production iOS bridge or preview. A new read invalidates the last.
class WorkflowReportReader {
  WorkflowReportReader(this._call, this._confirmedRoute);
  final WorkspaceSearchCall _call;
  final WorkspaceSearchSelection? Function() _confirmedRoute;
  static const maxBytes = 2 * 1024 * 1024;
  static const chunkBytes = 128 * 1024;
  static const _reports = {
    'text/html',
    'text/markdown',
    'text/x-markdown',
    'text/plain',
  };
  var _serial = 0;

  void cancel() => _serial++;

  Future<WorkflowReportResult> read(
    WorkspaceSearchSelection route,
    WorkflowReportVersion pin,
  ) async {
    final serial = ++_serial;
    if (!route.isBound || _confirmedRoute() != route) {
      return _status(WorkflowReportStatus.unavailable);
    }
    bool current() => serial == _serial && _confirmedRoute() == route;
    final data = BytesBuilder(copy: false);
    int? total;
    String? mediaType;
    try {
      while (current()) {
        final offset = data.length;
        final response = await _call(
          'zcode-agent',
          'conversationWorkflowRunArtifactReadV4',
          [
            {
              'workspacePath': route.rootPath,
              'workspaceIdentity': route.identity,
              'sessionId': pin.sessionId,
              'runId': pin.runId,
              'artifactId': pin.artifactId,
              'version': pin.version,
              'offset': offset,
              'limit': chunkBytes,
            },
          ],
        );
        if (!current()) return _status(WorkflowReportStatus.superseded);
        if (response is! Map || !response.containsKey('nextOffset')) {
          return _status(WorkflowReportStatus.unavailable);
        }
        final declared = response['totalBytes'];
        final type = response['mediaType'];
        final encoded = response['dataBase64'];
        if (declared is! int ||
            declared < 0 ||
            type is! String ||
            encoded is! String) {
          return _status(WorkflowReportStatus.invalid);
        }
        if (declared > maxBytes) return _status(WorkflowReportStatus.tooLarge);
        final mime = type.split(';').first.trim().toLowerCase();
        if (!_reports.contains(mime) ||
            (total != null && total != declared) ||
            (mediaType != null && mediaType != mime) ||
            encoded.length > ((chunkBytes + 2) ~/ 3) * 4) {
          return _status(WorkflowReportStatus.invalid);
        }
        total = declared;
        mediaType = mime;
        final bytes = base64Decode(encoded);
        final end = offset + bytes.length;
        final next = response['nextOffset'];
        if (bytes.length > chunkBytes ||
            end > total ||
            (next == null
                ? end != total
                : next is! int ||
                      next != end ||
                      next <= offset ||
                      end >= total)) {
          return _status(WorkflowReportStatus.invalid);
        }
        data.add(bytes);
        if (next == null) {
          final originalBytes = data.takeBytes().asUnmodifiableView();
          return (
            status: WorkflowReportStatus.ready,
            // Decode for source display; share/preview must not re-encode this
            // string, because UTF-8 decoding strips an initial BOM.
            content: utf8.decode(originalBytes),
            originalBytes: originalBytes,
            mediaType: mediaType,
          );
        }
      }
      return _status(WorkflowReportStatus.superseded);
    } on FormatException {
      return _status(WorkflowReportStatus.invalid);
    } catch (_) {
      return _status(
        current()
            ? WorkflowReportStatus.unavailable
            : WorkflowReportStatus.superseded,
      );
    }
  }

  static WorkflowReportResult _status(WorkflowReportStatus status) =>
      (status: status, content: null, mediaType: null, originalBytes: null);
}
