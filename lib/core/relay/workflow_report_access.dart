import 'workflow_report_reader.dart';
import 'workspace_file_search.dart';

/// One completed run, bound to the already-open parent conversation bridge.
final class WorkflowReportAccess {
  WorkflowReportAccess({
    required this.sessionId,
    required this.runId,
    required WorkspaceSearchSelection route,
    required WorkspaceSearchSelection? Function() confirmedRoute,
    required WorkspaceSearchCall call,
    this.connectionChanges = const Stream<void>.empty(),
  }) : _route = route,
       _confirmedRoute = confirmedRoute,
       _call = call;

  final String sessionId;
  final String runId;
  final WorkspaceSearchSelection _route;
  final WorkspaceSearchSelection? Function() _confirmedRoute;
  final WorkspaceSearchCall _call;
  final Stream<void> connectionChanges;
  Object _catalogIdentity = Object();
  bool get isCurrent => _route.isBound && _confirmedRoute() == _route;

  Future<List<WorkflowReportEntry>> list() async {
    _assertCurrent();
    final body = await _call(
      'zcode-agent',
      'conversationWorkflowRunArtifactsV4',
      [
        {
          'workspacePath': _route.rootPath,
          'workspaceIdentity': _route.identity,
          'sessionId': sessionId,
          'runId': runId,
        },
      ],
    );
    _assertCurrent();
    if (body is! Map || body['artifacts'] is! List) {
      throw StateError('Workflow reports unavailable');
    }
    final catalogIdentity = _catalogIdentity = Object();
    final reports = <WorkflowReportEntry>[];
    for (final item in (body['artifacts'] as List).take(32).whereType<Map>()) {
      final id = item['id'];
      final versions = item['versions'];
      if (id is! String || versions is! List || versions.length > 16) continue;
      for (final record in versions.reversed.whereType<Map>()) {
        final version = record['version'];
        final rawType = record['contentType'];
        if (version is! int || rawType is! String) continue;
        final type = rawType.split(';').first.trim().toLowerCase();
        if (!const {
          'text/html',
          'text/markdown',
          'text/x-markdown',
          'text/plain',
        }.contains(type))
          continue;
        final pin = WorkflowReportVersion.fromCatalog(
          sessionId: sessionId,
          runId: runId,
          artifactId: id,
          version: version,
          catalog: body,
        );
        if (pin == null) continue;
        final rawTitle = record['title'] ?? item['title'];
        reports.add(
          WorkflowReportEntry._(
            pin: pin,
            catalogIdentity: catalogIdentity,
            title:
                rawTitle is String &&
                    rawTitle.trim().isNotEmpty &&
                    rawTitle.length <= 120
                ? rawTitle.trim()
                : '工作流报告',
            mediaType: type,
            tooLarge:
                record['bytes'] is int &&
                (record['bytes'] as int) > WorkflowReportReader.maxBytes,
          ),
        );
      }
    }
    return List.unmodifiable(reports);
  }

  Future<WorkflowReportResult> read(WorkflowReportEntry entry) async {
    _assertCurrent();
    if (!identical(entry._catalogIdentity, _catalogIdentity) ||
        entry.pin.sessionId != sessionId ||
        entry.pin.runId != runId ||
        entry.tooLarge) {
      throw StateError('Workflow report revision unavailable');
    }
    final result = await WorkflowReportReader(
      _call,
      _confirmedRoute,
    ).read(_route, entry.pin);
    if (result.status == WorkflowReportStatus.ready &&
        result.mediaType != entry.mediaType) {
      return (
        status: WorkflowReportStatus.invalid,
        content: null,
        mediaType: null,
        originalBytes: null,
      );
    }
    return result;
  }

  void _assertCurrent() {
    if (!isCurrent) throw StateError('Workflow report route unavailable');
  }
}

final class WorkflowReportEntry {
  const WorkflowReportEntry._({
    required this.pin,
    required Object catalogIdentity,
    required this.title,
    required this.mediaType,
    required this.tooLarge,
  }) : _catalogIdentity = catalogIdentity;

  final Object _catalogIdentity;
  final WorkflowReportVersion pin;
  final String title;
  final String mediaType;
  final bool tooLarge;
}
