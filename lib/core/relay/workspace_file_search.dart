/// Offline-tested boundary for the official bounded desktop file-name/path
/// search. The production mobile bridge is deliberately not wired yet.
class WorkspaceSearchSelection {
  const WorkspaceSearchSelection({
    required this.rootPath,
    required this.identity,
    required this.hostId,
    required this.generation,
  });

  final String rootPath;
  final String identity;
  final String hostId;
  final int generation;

  bool get isBound =>
      rootPath.isNotEmpty && identity.isNotEmpty && hostId.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is WorkspaceSearchSelection &&
      other.rootPath == rootPath &&
      other.identity == identity &&
      other.hostId == hostId &&
      other.generation == generation;

  @override
  int get hashCode => Object.hash(rootPath, identity, hostId, generation);
}

enum WorkspaceSearchStatus { ready, unavailable, invalid, superseded }

class WorkspaceSearchHit {
  const WorkspaceSearchHit(this.relativePath, this.isDirectory);
  final String relativePath;
  final bool isDirectory;
}

typedef WorkspaceSearchResult = ({
  WorkspaceSearchStatus status,
  List<WorkspaceSearchHit> hits,
});
typedef WorkspaceSearchCall =
    Future<Object?> Function(
      String channel,
      String method,
      List<Map<String, Object>> args,
    );

/// An ephemeral controller for a single search view. No fallbacks that crawl
/// the workspace, and no raw file reads, terminal calls, or index downloads.
class WorkspaceFileSearch {
  WorkspaceFileSearch(this._call, this._confirmedRoute);
  final WorkspaceSearchCall _call;
  final WorkspaceSearchSelection? Function() _confirmedRoute;

  static const resultLimit = 40;
  static const _maxQueryLength = 160;
  int _serial = 0;

  void cancel() => _serial++;

  Future<WorkspaceSearchResult> search(
    WorkspaceSearchSelection selection,
    String text,
  ) async {
    final serial = ++_serial;
    final query = text.trim();
    if (query.isEmpty) return _empty(WorkspaceSearchStatus.ready);
    if (query.length > _maxQueryLength ||
        query.contains(RegExp(r'[\x00-\x1f]'))) {
      return _empty(WorkspaceSearchStatus.invalid);
    }
    if (!selection.isBound || _confirmedRoute() != selection) {
      return _empty(WorkspaceSearchStatus.unavailable);
    }
    bool stillCurrent() => serial == _serial && _confirmedRoute() == selection;

    try {
      final body = await _call('file', 'searchWorkspaceFiles', [
        {
          'rootPath': selection.rootPath,
          'workspaceIdentity': selection.identity,
          'query': query,
          'limit': resultLimit,
        },
      ]);
      if (!stillCurrent()) return _empty(WorkspaceSearchStatus.superseded);
      final raw = body is Map ? body['raw'] : body;
      if (raw is! List || raw.length > resultLimit) {
        return _empty(WorkspaceSearchStatus.unavailable);
      }
      final hits = <WorkspaceSearchHit>[];
      final seen = <String>{};
      for (final row in raw) {
        final hit = _validate(row, selection.rootPath);
        if (hit == null) return _empty(WorkspaceSearchStatus.unavailable);
        if (seen.add(hit.relativePath)) hits.add(hit);
      }
      return (
        status: WorkspaceSearchStatus.ready,
        hits: List<WorkspaceSearchHit>.unmodifiable(hits),
      );
    } catch (_) {
      return _empty(
        stillCurrent()
            ? WorkspaceSearchStatus.unavailable
            : WorkspaceSearchStatus.superseded,
      );
    }
  }

  static WorkspaceSearchResult _empty(WorkspaceSearchStatus status) =>
      (status: status, hits: const []);

  static WorkspaceSearchHit? _validate(Object? raw, String root) {
    if (raw is! Map) return null;
    final rel = raw['relativePath'];
    final path = raw['path'];
    final type = raw['type'];
    if (rel is! String ||
        path is! String ||
        (type != 'file' && type != 'directory') ||
        rel.length > 4096 ||
        rel.contains(RegExp(r'[\x00-\x1f]'))) {
      return null;
    }
    final portable = rel.replaceAll(r'\', '/');
    final components = portable.split('/');
    if (components.any((s) => s.isEmpty || s == '.' || s == '..') ||
        RegExp(r'^[A-Za-z]:').hasMatch(portable)) {
      return null;
    }
    final prefix = root.replaceAll(r'\', '/').replaceFirst(RegExp(r'/+$'), '');
    if (path.replaceAll(r'\', '/') != '$prefix/$portable' ||
        raw['name'] != components.last) {
      return null;
    }
    // Only the validated relative path reaches the view; the supplied absolute
    // result path is not usable as a new RPC target.
    return WorkspaceSearchHit(portable, type == 'directory');
  }
}
