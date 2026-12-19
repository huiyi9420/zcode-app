import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/relay/workflow_runs.dart';
import '../../../shared/widgets/chat_tool_panel.dart';
import '../../../providers/chat_provider.dart';
import 'workflow_actor_session.dart';
import 'workflow_report_panel.dart';

Future<void> showWorkflowDirectory(BuildContext context, ChatRef chat) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => WorkflowDirectory(chat: chat),
    );

class WorkflowDirectory extends ConsumerStatefulWidget {
  const WorkflowDirectory({super.key, required this.chat});
  final ChatRef chat;

  @override
  ConsumerState<WorkflowDirectory> createState() => _WorkflowDirectoryState();
}

class _WorkflowDirectoryState extends ConsumerState<WorkflowDirectory> {
  List<WorkflowRun> _history = const [];
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final journal = await ref
          .read(chatProvider(widget.chat).notifier)
          .fetchWorkflowJournal();
      if (mounted) {
        setState(() => _history = WorkflowRun.parseList(journal['runs']));
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      chatProvider(widget.chat).select(
        (s) => workflowRunsFor(s).values.map((r) => (r.id, r.status)).join('|'),
      ),
      (_, _) => _refresh(),
    );
    final current = workflowRunsFor(ref.watch(chatProvider(widget.chat)));
    final summaries = {for (final saved in _history) saved.id: saved};
    final all = <String, WorkflowRun>{
      ...summaries,
      for (final run in current.values)
        run.id: summaries[run.id] == null
            ? run
            : run.withSummary(summaries[run.id]!),
    };
    final active = all.values.where((r) => r.isActive).toList();
    final ended = all.values.where((r) => !r.isActive).toList()
      ..sort(
        (a, b) => workflowInt(
          b.data['updatedAt'],
        ).compareTo(workflowInt(a.data['updatedAt'])),
      );

    Widget record(WorkflowRun run) => ListTile(
      leading: Icon(run.isActive ? Icons.hub_outlined : Icons.history),
      title: Text(run.label, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          run.statusLabel,
          if (run.currentPhase.isNotEmpty && run.currentPhase != run.label)
            run.currentPhase,
          if (run.total > 0) '${run.settled}/${run.total} 节点已结束',
        ].join(' · '),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (_) => WorkflowRunDetail(chat: widget.chat, initial: run),
          ),
        );
        if (mounted) _refresh();
      },
    );

    final content = SafeArea(
      top: false,
      child: Column(
        children: [
          ListTile(
            title: const Text('当前会话的工作流'),
            trailing: IconButton(
              tooltip: '刷新运行记录',
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh),
            ),
          ),
          if (_loading) const LinearProgressIndicator(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  ListTile(title: Text('执行中 · ${active.length}')),
                  if (active.isEmpty)
                    const ListTile(subtitle: Text('没有正在执行的工作流')),
                  ...active.map(record),
                  const Divider(),
                  ListTile(title: Text('历史记录 · ${ended.length}')),
                  if (_failed)
                    const ListTile(subtitle: Text('暂时读不到桌面端的历史记录，可下拉重试。')),
                  if (!_failed && !_loading && ended.isEmpty)
                    const ListTile(subtitle: Text('此会话暂无历史记录')),
                  ...ended.map(record),
                  if (_history.length >= 64)
                    const ListTile(subtitle: Text('桌面端本次返回最近 64 条运行记录。')),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return ChatToolPanel.of(context) == null
        ? FractionallySizedBox(heightFactor: .78, child: content)
        : content;
  }
}

class WorkflowRunDetail extends ConsumerStatefulWidget {
  final ChatRef chat;
  final WorkflowRun initial;
  const WorkflowRunDetail({
    super.key,
    required this.chat,
    required this.initial,
  });

  @override
  ConsumerState<WorkflowRunDetail> createState() => _WorkflowRunDetailState();
}

class _WorkflowRunDetailState extends ConsumerState<WorkflowRunDetail> {
  final Map<int, Map<String, dynamic>> _events = {};
  bool _loading = false;
  bool _failed = false;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await ref
          .read(chatProvider(widget.chat).notifier)
          .fetchWorkflowJournal(
            runId: widget.initial.id,
            afterSequence: _events.isEmpty ? null : _events.keys.last,
          );
      if (!mounted) return;
      final events =
          workflowRows(result['events'])
              .where(
                (e) =>
                    e['sequence'] is int &&
                    workflowText(e['type'] ?? e['eventType']).isNotEmpty,
              )
              .toList()
            ..sort(
              (a, b) => workflowInt(
                a['sequence'],
              ).compareTo(workflowInt(b['sequence'])),
            );
      setState(() {
        for (final event in events) {
          _events[workflowInt(event['sequence'])] = event;
        }
        _hasMore = result['hasMore'] == true;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatProvider(widget.chat));
    final run =
        workflowRunsFor(
          state,
        )[widget.initial.id]?.withSummary(widget.initial) ??
        widget.initial;
    final phases = <String>{
      for (final phase
          in (run.data['phaseNames'] as List? ?? const []).whereType<String>())
        if (phase.isNotEmpty) phase,
      for (final phase in run.phases)
        if (workflowText(phase['name']).isNotEmpty) workflowText(phase['name']),
      if (run.currentPhase.isNotEmpty) run.currentPhase,
      for (final node in run.nodes)
        if (workflowText(node['phaseName']).isNotEmpty)
          workflowText(node['phaseName']),
      for (final event in _events.values)
        if ((event['type'] ?? event['eventType']) == 'phase-entered' &&
            workflowText(workflowObject(event['payload'])['name']).isNotEmpty)
          workflowText(workflowObject(event['payload'])['name']),
    };
    final actors = workflowActorsFor(run, _events.values);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final stages = phases.toList(growable: false);
    final current = stages.indexOf(run.currentPhase);
    final stepProgress = current >= 0 && stages.length > 1 && run.isActive;
    final badgeColor = run.status == 'errored' ? colors.error : colors.primary;

    return Scaffold(
      appBar: AppBar(
        title: const Text('工作流详情'),
        leading: ChatToolPanel.backButton(context),
        actions: [
          if (ChatToolPanel.closeButton(context) case final Widget close) close,
          IconButton(
            tooltip: '刷新运行记录',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 26),
            children: [
              _WorkflowCard(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        run.label,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          height: 1.24,
                        ),
                      ),
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _WorkflowBadge(run.statusLabel, badgeColor),
                          if (stepProgress)
                            Text(
                              '第 ${current + 1} / ${stages.length} 阶段',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          if (run.total > 0)
                            Text(
                              '${run.settled}/${run.total} 节点已结束',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                      if (stepProgress) ...[
                        const SizedBox(height: 10),
                        Text(
                          run.currentPhase,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            for (var i = 0; i < stages.length; i++)
                              Expanded(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    right: i == stages.length - 1 ? 0 : 4,
                                  ),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: i < current
                                          ? colors.primary.withValues(
                                              alpha: .52,
                                            )
                                          : i == current
                                          ? colors.primary
                                          : colors.outlineVariant.withValues(
                                              alpha: .65,
                                            ),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: const SizedBox(height: 3),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (actors.isNotEmpty) ...[
                _WorkflowSectionTitle('子代理', count: actors.length),
                _WorkflowCard(
                  child: Column(
                    children: [
                      for (var i = 0; i < actors.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            indent: 52,
                            endIndent: 14,
                            color: colors.outlineVariant.withValues(alpha: .48),
                          ),
                        _actorRow(actors[i], run, i),
                      ],
                    ],
                  ),
                ),
              ],
              if (stages.isNotEmpty) ...[
                _WorkflowSectionTitle(
                  '阶段时间线',
                  count: stages.length,
                  key: const ValueKey('workflow-stages'),
                ),
                _WorkflowCard(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        for (var i = 0; i < stages.length; i++)
                          _stageRow(run, stages[i], i, current),
                      ],
                    ),
                  ),
                ),
              ],
              if (defaultTargetPlatform == TargetPlatform.iOS && !run.isActive)
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('工作流报告'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    CupertinoPageRoute<void>(
                      builder: (_) => WorkflowReportPanel(
                        open: () => ref
                            .read(chatProvider(widget.chat).notifier)
                            .openWorkflowReports(run.id),
                      ),
                    ),
                  ),
                ),
              if (run.error.isNotEmpty)
                ListTile(title: const Text('失败信息'), subtitle: Text(run.error)),
              if (run.result.isNotEmpty)
                ListTile(title: const Text('结果摘要'), subtitle: Text(run.result)),
              const SizedBox(height: 12),
              _WorkflowCard(
                child: ExpansionTile(
                  initiallyExpanded: stages.isEmpty && actors.isEmpty,
                  title: const Text('运行事件'),
                  subtitle: _events.isEmpty
                      ? null
                      : Text('已读取 ${_events.length} 条'),
                  children: [
                    if (_loading) const LinearProgressIndicator(minHeight: 2),
                    if (_failed)
                      const ListTile(subtitle: Text('暂时读不到事件记录，可点刷新重试。')),
                    if (!_failed && !_loading && _events.isEmpty)
                      const ListTile(subtitle: Text('桌面端未返回事件。')),
                    for (final event in _events.values)
                      ListTile(
                        dense: true,
                        title: Text(
                          workflowEventLabel(
                            workflowText(event['type'] ?? event['eventType']),
                          ),
                        ),
                        subtitle: _eventSummary(event),
                      ),
                    if (_hasMore)
                      TextButton(
                        onPressed: _loading ? null : _load,
                        child: const Text('加载更多事件'),
                      ),
                  ],
                ),
              ),
              if (_hasMore && !run.isActive)
                TextButton(
                  onPressed: _loading ? null : _load,
                  child: const Text('查找更多历史子代理'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actorRow(Map<String, dynamic> actor, WorkflowRun run, int i) {
    final colors = Theme.of(context).colorScheme;
    final rawName = workflowText(actor['name']).trim();
    final name = rawName.isNotEmpty ? rawName : '子代理 ${i + 1}';
    final sessionId = workflowText(actor['sessionId']).trim();
    final phase = workflowText(actor['phaseName']);
    final available =
        sessionId.isNotEmpty &&
        sessionId != widget.chat.taskId &&
        sessionId.length <= 256;
    final rawStatus = workflowText(actor['status']);
    final active =
        run.isActive && (rawStatus == 'running' || rawStatus == 'executing');
    final status = switch (rawStatus) {
      'running' || 'executing' => run.isActive ? '运行中' : '运行已结束',
      'waiting' || 'queued' || 'pending' => run.isActive ? '等待中' : '未执行',
      'completed' || 'success' || 'idle' => '已结束',
      'failed' || 'error' || 'errored' => '失败',
      'stopped' || 'cancelled' => '已停止',
      _ => '状态未知',
    };

    return ListTile(
      dense: true,
      minTileHeight: 54,
      minLeadingWidth: 28,
      horizontalTitleGap: 10,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: Icon(
        Icons.smart_toy_outlined,
        size: 19,
        color: active ? colors.primary : colors.onSurfaceVariant,
      ),
      title: Text(
        name,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        [
          status,
          if (phase.isNotEmpty) phase,
          if (!available) '暂无会话',
        ].join(' · '),
      ),
      trailing: available
          ? const Icon(Icons.chevron_right_rounded, size: 20)
          : null,
      onTap: !available
          ? null
          : () => Navigator.of(context).push(
              CupertinoPageRoute<void>(
                builder: (_) => WorkflowActorSession(
                  chat: widget.chat,
                  sessionId: sessionId,
                  name: name,
                  phase: phase,
                  live:
                      run.isActive &&
                      !const {
                        'completed',
                        'success',
                        'failed',
                        'error',
                        'errored',
                        'stopped',
                        'cancelled',
                      }.contains(rawStatus),
                ),
              ),
            ),
    );
  }

  Widget _stageRow(WorkflowRun run, String phase, int index, int current) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final nodes = run.nodes.where((n) => n['phaseName'] == phase).toList();
    final settled = nodes.where((n) => n['phase'] == 'settled').length;
    final now = run.isActive && current == index;
    final done =
        !now &&
        (run.status == 'completed' ||
            (nodes.isNotEmpty && settled == nodes.length));
    final tint = now || done ? cs.primary : cs.onSurfaceVariant;
    final meta = [
      if (now) '当前阶段' else if (done) '已结束',
      if (nodes.isNotEmpty) '$settled/${nodes.length} 节点',
    ];
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: now ? cs.primary.withValues(alpha: .10) : null,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(9, 8, 10, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 23,
              height: 23,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tint.withValues(alpha: now ? .20 : .10),
              ),
              child: done
                  ? Icon(Icons.check_rounded, size: 14, color: tint)
                  : Text(
                      '${index + 1}',
                      style: theme.textTheme.labelSmall?.copyWith(color: tint),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    phase,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: now ? FontWeight.w600 : FontWeight.w500,
                      height: 1.32,
                    ),
                  ),
                  if (meta.isNotEmpty)
                    Text(
                      meta.join(' · '),
                      style: theme.textTheme.labelSmall?.copyWith(color: tint),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _eventSummary(Map<String, dynamic> event) {
    final data = workflowObject(event['payload']);
    final values = [
      workflowText(data['phaseName']),
      if ((event['type'] ?? event['eventType']) == 'phase-entered' ||
          (event['type'] ?? event['eventType']) == 'actor-created')
        workflowText(data['name']),
      workflowText(data['actorName']),
      if (event['truncated'] == true) '原事件已截断',
    ].where((value) => value.isNotEmpty).toSet();
    return values.isEmpty ? null : Text(values.join(' · '));
  }
}

class _WorkflowCard extends StatelessWidget {
  const _WorkflowCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(17);
    return Material(
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      borderRadius: radius,
      child: child,
    );
  }
}

class _WorkflowBadge extends StatelessWidget {
  const _WorkflowBadge(this.label, this.tint);
  final String label;
  final Color tint;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      color: tint.withValues(alpha: .13),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: tint,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _WorkflowSectionTitle extends StatelessWidget {
  const _WorkflowSectionTitle(this.title, {super.key, required this.count});
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(3, 16, 3, 7),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(text: title),
          TextSpan(
            text: '  $count',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    ),
  );
}

String workflowEventLabel(String type) =>
    switch (type.replaceAll(RegExp('[^a-zA-Z]'), '').toLowerCase()) {
      'runstarted' || 'runlaunched' => '运行开始',
      'runsettled' => '运行结束',
      'actorcreated' => '创建子代理',
      'nodequeued' => '节点已排队',
      'nodedispatched' => '节点已派发',
      'nodeexecuting' => '节点执行中',
      'nodesettled' => '节点已结束',
      'phaseentered' => '进入阶段',
      'report' => '报告',
      'usageupdated' => '用量更新',
      _ => type,
    };
