import 'dart:async';

enum SearchPhase { tree, waiting, results, empty, loadedOnly, unavailable }

typedef SearchView = ({SearchPhase phase, List<String> paths});

/// Offline presentation state only. The adapter supplies only validated
/// relative path results from a known, authorized desktop workspace.
/// A null result means the desktop does not support the whole-workspace search.
final class WorkspaceSearchState {
  WorkspaceSearchState({
    required this.search,
    required this.isCurrentRoute,
    required this.onChange,
    this.delay = const Duration(milliseconds: 220),
  });

  final Future<List<String>?> Function(String query) search;
  final bool Function() isCurrentRoute;
  final void Function(SearchView view) onChange;
  final Duration delay;
  Timer? _timer;
  int _revision = 0;
  bool _disposed = false;

  void setQuery(String value) {
    if (_disposed) return;
    final revision = ++_revision;
    _timer?.cancel();
    final query = value.trim();
    bool current() => !_disposed && _revision == revision && isCurrentRoute();
    void emit(SearchPhase phase, [List<String> paths = const []]) {
      if (current()) onChange((phase: phase, paths: List.unmodifiable(paths)));
    }

    if (!current()) return;
    if (query.isEmpty) {
      emit(SearchPhase.tree);
      return;
    }
    emit(SearchPhase.waiting);
    _timer = Timer(delay, () async {
      if (!current()) return;
      try {
        final results = await search(query);
        if (results == null) {
          emit(SearchPhase.loadedOnly);
        } else if (results.isEmpty) {
          emit(SearchPhase.empty);
        } else {
          emit(SearchPhase.results, results);
        }
      } catch (_) {
        emit(SearchPhase.unavailable);
      }
    });
  }

  /// Call on workspace/host/connection change before replacing the route.
  void invalidate() {
    if (_disposed) return;
    _revision++;
    _timer?.cancel();
    onChange((phase: SearchPhase.tree, paths: const []));
  }

  void dispose() {
    _disposed = true;
    _revision++;
    _timer?.cancel();
  }
}
