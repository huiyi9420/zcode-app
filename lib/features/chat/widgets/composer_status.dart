import 'package:flutter/material.dart';

import '../../../providers/chat_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';

/// Desktop-style live shortcuts, kept outside the collapsed execution transcript.
class ComposerStatusBar extends StatelessWidget {
  final List<PlanItem> plan;
  final bool responding;
  final int active;
  final VoidCallback onPlan;
  final VoidCallback onAgents;
  final int activeWorkflows;
  final VoidCallback? onWorkflows;

  const ComposerStatusBar({
    super.key,
    required this.plan,
    required this.responding,
    required this.active,
    required this.onPlan,
    required this.onAgents,
    this.activeWorkflows = 0,
    this.onWorkflows,
  });

  @override
  Widget build(BuildContext context) {
    final showWorkflows = activeWorkflows > 0 && onWorkflows != null;
    if (plan.isEmpty && active == 0 && !showWorkflows) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final done = plan
        .where((item) => item.status == TodoStatus.completed)
        .length;
    final running =
        responding || plan.any((item) => item.status == TodoStatus.inProgress);
    final phase = done == plan.length ? '已完成' : (running ? '处理中' : '待处理');
    Widget chip(
      IconData icon,
      String tooltip,
      Widget child,
      VoidCallback press,
    ) => Tooltip(
      message: tooltip,
      child: ActionChip(
        visualDensity: VisualDensity.compact,
        shape: const StadiumBorder(),
        avatar: Icon(icon, size: 15),
        label: child,
        labelStyle: theme.textTheme.labelMedium,
        onPressed: press,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            if (plan.isNotEmpty)
              chip(
                Icons.checklist_rounded,
                '查看任务进度',
                Text('$phase $done/${plan.length}'),
                onPlan,
              ),
            if (showWorkflows)
              chip(
                Icons.hub_outlined,
                '查看工作流与历史',
                Text('工作流 $activeWorkflows'),
                onWorkflows!,
              ),
            if (active > 0)
              chip(
                Icons.account_tree_outlined,
                '查看活跃子代理和后台终端',
                Text('活跃中 $active'),
                onAgents,
              ),
          ],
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
