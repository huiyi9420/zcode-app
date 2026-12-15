import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../../../shared/widgets/chat_tool_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/relay/relay_events.dart';
import '../../../providers/chat_provider.dart';

/// Workflow actors are inspectable without creating another controller,
/// sending a message, or affecting the parent conversation.
class WorkflowActorSession extends ConsumerStatefulWidget {
  const WorkflowActorSession({
    super.key,
    required this.chat,
    required this.sessionId,
    required this.name,
    required this.phase,
    required this.live,
  });

  final ChatRef chat;
  final String sessionId;
  final String name;
  final String phase;
  final bool live;

  @override
  ConsumerState<WorkflowActorSession> createState() =>
      _WorkflowActorSessionState();
}

class _WorkflowActorSessionState extends ConsumerState<WorkflowActorSession>
    with WidgetsBindingObserver {
  final _rows = SplayTreeMap<int, V4Row>();
  final _scroll = ScrollController();
  Timer? _timer;
  bool _foreground = true;
  bool _loading = false;
  bool _more = false;
  bool _failed = false;
  bool _failedOlder = false;
  bool _loadedOlder = false;
  int? _logEpoch;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed => true,
      _ => false,
    };
    _load();
    if (widget.live) {
      _timer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (_foreground && ModalRoute.of(context)?.isCurrent == true) _load();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool older = false}) async {
    if (_loading || (older && (!_more || _rows.isEmpty))) return;
    final before = older ? _rows.firstKey() : null;
    final follow =
        !older && (!_scroll.hasClients || _scroll.position.extentAfter < 80);
    setState(() {
      _loading = true;
      if (older) {
        _failedOlder = false;
      } else {
        _failed = false;
      }
    });
    try {
      final page = await ref
          .read(chatProvider(widget.chat).notifier)
          .fetchWorkflowActorTranscript(widget.sessionId, beforeRowId: before);
      if (!mounted) return;
      setState(() {
        if (page.logEpoch != null &&
            _logEpoch != null &&
            page.logEpoch != _logEpoch) {
          _rows.clear();
          _loadedOlder = false;
        }
        _logEpoch = page.logEpoch ?? _logEpoch;
        for (final row in page.rows) {
          final old = _rows[row.rowId];
          if (row.rowId > 0 &&
              (before == null || row.rowId < before) &&
              (old == null || row.revision >= old.revision)) {
            _rows[row.rowId] = row;
          }
        }
        if (!_loadedOlder || older) {
          _more =
              page.hasMore &&
              _rows.isNotEmpty &&
              (before == null || _rows.firstKey()! < before);
        }
        if (older) _loadedOlder = true;
      });
      if (follow) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          if (older) {
            _failedOlder = true;
          } else {
            _failed = true;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<({String role, String text, int id})> get _transcript {
    final lines = <({String role, String text, int id})>[];
    var previousTurn = '';
    var previousText = false;
    var executionCount = 0;
    var executionId = 0;
    void flushExecution() {
      if (executionCount == 0) return;
      lines.add((role: 'activity', text: '$executionCount', id: executionId));
      executionCount = 0;
    }

    for (final row in _rows.values) {
      switch (row) {
        case V4UserInputRow() when row.text.trim().isNotEmpty:
          flushExecution();
          lines.add((role: 'task', text: row.text, id: row.rowId));
          previousText = false;
        case V4AssistantTextRow() when row.text.isNotEmpty:
          flushExecution();
          if (previousText && previousTurn == row.turnId) {
            final previous = lines.removeLast();
            lines.add((
              role: 'reply',
              text: previous.text + row.text,
              id: previous.id,
            ));
          } else {
            lines.add((role: 'reply', text: row.text, id: row.rowId));
          }
          previousTurn = row.turnId;
          previousText = true;
        case V4ToolCallRow() || V4SubagentRow():
          if (executionCount == 0) executionId = row.rowId;
          executionCount++;
          previousText = false;
        default:
          break;
      }
    }
    flushExecution();
    return lines;
  }

  List<V4Row> _executionRows(int start, int count) => _rows.values
      .where(
        (row) =>
            row.rowId >= start &&
            (row is V4ToolCallRow || row is V4SubagentRow),
      )
      .take(count)
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final transcript = _transcript;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name),
        leading: ChatToolPanel.backButton(context),
        actions: [
          if (ChatToolPanel.closeButton(context) case final Widget close) close,
          IconButton(
            tooltip: '刷新子代理会话',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (_loading && _rows.isEmpty)
              const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  children: [
                    Text(
                      [
                        '子代理会话 · 只读',
                        if (widget.phase.isNotEmpty) widget.phase,
                      ].join('  /  '),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_more)
                      Align(
                        alignment: Alignment.center,
                        child: TextButton(
                          onPressed: _loading ? null : () => _load(older: true),
                          child: Text(_failedOlder ? '重试加载更早消息' : '加载更早消息'),
                        ),
                      ),
                    if (_failed) const Text('桌面端暂时未返回子代理会话。可下拉重试。'),
                    if (!_loading && !_failed && transcript.isEmpty)
                      const Text('这个子代理暂时没有可显示的消息。'),
                    for (final item in transcript)
                      if (item.role == 'activity')
                        ExpansionTile(
                          key: ValueKey(item.id),
                          dense: true,
                          tilePadding: EdgeInsets.zero,
                          leading: const Icon(Icons.bolt_outlined, size: 17),
                          title: Text('执行记录 · ${item.text}'),
                          children: [
                            for (final row in _executionRows(
                              item.id,
                              int.parse(item.text),
                            ))
                              ListTile(
                                dense: true,
                                title: Text(switch (row) {
                                  V4ToolCallRow() => row.toolName,
                                  V4SubagentRow() => row.subagentType,
                                  _ => '',
                                }),
                                subtitle: Text(switch (row) {
                                  V4ToolCallRow() => _runLabel(row.status),
                                  V4SubagentRow() => _runLabel(row.status),
                                  _ => '',
                                }),
                              ),
                          ],
                        )
                      else
                        Padding(
                          key: ValueKey(item.id),
                          padding: const EdgeInsets.only(bottom: 14),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: item.role == 'task'
                                  ? cs.surfaceContainerHigh
                                  : cs.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.role == 'task' ? '分配的任务' : widget.name,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  SelectableText(
                                    item.text,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      height: 1.45,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _runLabel(String status) => switch (status) {
  'running' || 'executing' => '运行中',
  'success' || 'completed' => '已完成',
  'error' || 'failed' => '失败',
  'cancelled' || 'stopped' => '已停止',
  'queued' || 'pending' => '等待执行',
  _ => '状态未知',
};
