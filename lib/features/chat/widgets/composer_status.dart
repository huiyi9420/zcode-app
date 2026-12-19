import 'package:flutter/material.dart';

import '../../../providers/chat_provider.dart';
import '../../../providers/git_provider.dart' show ComposerGitStats;
import '../../../shared/theme/app_design_tokens.dart';

/// A single, horizontally scrollable row when the status shortcuts overflow.
class ComposerStatusBar extends StatefulWidget {
  final List<PlanItem> plan;
  final bool responding;
  final int active;
  final int ended;
  final bool showActivityHistory;
  final VoidCallback onPlan;
  final VoidCallback onAgents;
  final ComposerGitStats? changes;
  final VoidCallback? onChanges;

  const ComposerStatusBar({
    super.key,
    required this.plan,
    required this.responding,
    required this.active,
    this.ended = 0,
    this.showActivityHistory = false,
    required this.onPlan,
    required this.onAgents,
    this.changes,
    this.onChanges,
  });

  @override
  State<ComposerStatusBar> createState() => _ComposerStatusBarState();
}

class _ComposerStatusBarState extends State<ComposerStatusBar> {
  final _scroll = ScrollController();
  bool _overflowed = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _metricsChanged(ScrollMetricsNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.horizontal) {
      return false;
    }
    final overflow = notification.metrics.maxScrollExtent > 0.5;
    final initialOverflow = overflow && !_overflowed;
    _overflowed = overflow;
    if (initialOverflow &&
        _scroll.hasClients &&
        _scroll.offset == 0 &&
        !_scroll.position.isScrollingNotifier.value) {
      // Start between the ends so both partial edges hint at more content.
      // Do not re-center on subsequent counts while the reader is scrolling.
      _scroll.jumpTo(notification.metrics.maxScrollExtent / 2);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final changes = widget.changes;
    final showChanges =
        changes != null && changes.files > 0 && widget.onChanges != null;
    if (plan.isEmpty &&
        widget.active == 0 &&
        widget.ended == 0 &&
        !widget.showActivityHistory &&
        !showChanges) {
      _overflowed = false;
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final done = plan
        .where((item) => item.status == TodoStatus.completed)
        .length;
    final running =
        widget.responding ||
        plan.any((item) => item.status == TodoStatus.inProgress);
    final phase = done == plan.length ? '已完成' : (running ? '处理中' : '待处理');
    Widget chip(
      Widget icon,
      String tooltip,
      String caption,
      VoidCallback press,
    ) => Tooltip(
      message: tooltip,
      child: ActionChip(
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        shape: const StadiumBorder(),
        avatar: IconTheme.merge(
          data: const IconThemeData(size: 15),
          child: icon,
        ),
        label: Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis),
        labelStyle: theme.textTheme.labelMedium,
        onPressed: press,
      ),
    );
    final chips = [
      if (plan.isNotEmpty)
        chip(
          const Icon(Icons.checklist_rounded),
          '查看任务进度',
          '$phase $done/${plan.length}',
          widget.onPlan,
        ),
      if (widget.active > 0)
        chip(
          const _ActiveMonitorIcon(),
          '查看活跃任务',
          '活跃中 ${widget.active}',
          widget.onAgents,
        ),
      if (widget.active == 0 && widget.ended > 0)
        chip(
          const Icon(Icons.monitor_heart_outlined),
          '查看已结束的活动',
          '已结束 ${widget.ended}',
          widget.onAgents,
        )
      else if (widget.active == 0 && widget.showActivityHistory)
        chip(
          const Icon(Icons.monitor_heart_outlined),
          '查看活动历史',
          '活动历史',
          widget.onAgents,
        ),
      if (showChanges)
        chip(
          const Icon(Icons.difference_outlined),
          '查看文件变更 · ${changes.files} 个文件 · +${changes.added} −${changes.removed}',
          '${changes.files} 个变更 +${changes.added} −${changes.removed}',
          widget.onChanges!,
        ),
    ];
    return LayoutBuilder(
      builder: (context, limits) =>
          NotificationListener<ScrollMetricsNotification>(
            onNotification: _metricsChanged,
            child: SingleChildScrollView(
              key: const ValueKey('composer-shortcut-scroll'),
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.hardEdge,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: limits.maxWidth),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final (i, item) in chips.indexed) ...[
                        if (i > 0) const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: limits.maxWidth * .64,
                          ),
                          child: item,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
    );
  }
}

class ComposerPlanSheet extends StatelessWidget {
  final List<PlanItem> plan;
  const ComposerPlanSheet({super.key, required this.plan});

  @override
  Widget build(BuildContext context) {
    final done = plan
        .where((item) => item.status == TodoStatus.completed)
        .length;
    return FractionallySizedBox(
      heightFactor: .63,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            ListTile(title: Text('任务进度 $done/${plan.length}')),
            Expanded(
              child: ListView.builder(
                itemCount: plan.length,
                itemBuilder: (context, index) {
                  final item = plan[index];
                  final (icon, status) = switch (item.status) {
                    TodoStatus.completed => (Icons.check_circle_outline, '已完成'),
                    TodoStatus.inProgress => (Icons.timelapse_rounded, '进行中'),
                    TodoStatus.pending => (Icons.radio_button_unchecked, '待处理'),
                  };
                  return ListTile(
                    leading: Icon(icon),
                    title: Text(item.content),
                    subtitle: Text(status),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Desktop-style activity monitor, distinct from the workflow tree.
class _ActiveMonitorIcon extends StatelessWidget {
  const _ActiveMonitorIcon();

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return CustomPaint(
      key: const ValueKey('composer-active-monitor'),
      size: const Size.square(15),
      painter: _ActiveMonitorPainter(
        (theme.color ?? Theme.of(context).colorScheme.onSurface).withValues(
          alpha: theme.opacity ?? 1,
        ),
      ),
    );
  }
}

class _ActiveMonitorPainter extends CustomPainter {
  const _ActiveMonitorPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(2, 3, 22, 17),
        const Radius.circular(2),
      ),
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(5, 10.5)
        ..lineTo(8, 10.5)
        ..lineTo(10, 7)
        ..lineTo(13, 13.5)
        ..lineTo(15, 10.5)
        ..lineTo(19, 10.5)
        ..moveTo(12, 17)
        ..lineTo(12, 21)
        ..moveTo(8, 21)
        ..lineTo(16, 21),
      stroke,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ActiveMonitorPainter oldDelegate) =>
      color != oldDelegate.color;
}
