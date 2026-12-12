import 'package:flutter/material.dart';

import '../../../providers/chat_provider.dart';
import 'chat_helpers.dart';
import '../../../shared/theme/app_design_tokens.dart';

/// 计划列表行专用密度常量 (比通用 AppSpacing 更紧凑的列表密度, 语义化命名)
const double _kPlanRowVGap = 1; // 行间距
const double _kPlanRowVPad = 3; // 行上下内边距
const double _kPlanRowHGap = 6; // 行内水平间距 (序号/图标/标题之间, 面板头部同密度)

class ErrorBanner extends StatelessWidget {
  final String message;
  final ThemeData theme;
  final VoidCallback? onRetry;

  const ErrorBanner({required this.message, required this.theme, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: theme.colorScheme.errorContainer,
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: theme.colorScheme.onErrorContainer,
                fontSize: AppTextSizes.bodySm,
              ),
            ),
          ),
          if (onRetry != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: GestureDetector(
                onTap: onRetry,
                behavior: HitTestBehavior.opaque,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.refresh_rounded,
                      size: 14,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '重试',
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                        fontSize: AppTextSizes.label,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Todo 计划列表 (来自 runtime.plan[])
///
/// AI 用 TodoWrite 工具产出的任务清单, 实时反映执行进度
/// (pending → in_progress → completed)。默认折叠只显示进度摘要,
/// 展开后列出每项 + 状态图标。
class PlanList extends StatefulWidget {
  final List<PlanItem> plan;
  final ThemeData theme;
  final bool isResponding;

  const PlanList({
    required this.plan,
    required this.theme,
    required this.isResponding,
  });

  @override
  State<PlanList> createState() => PlanListState();
}

class PlanListState extends State<PlanList>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;

  /// 每行定位锚点 (自动滚动跟随时定位当前步骤行)
  final _rowKeys = <int, GlobalKey>{};

  /// 上一次当前步骤索引 — 跨 build 检测步骤推进, 滚动跟随只在变化时触发
  int _lastCurrentIndex = -1;

  /// 展开动画进行中 — 结束时 (AnimatedSize.onEnd) 基于最终布局补一次滚动,
  /// 避免动画中途布局导致的停靠位置偏差
  bool _expanding = false;

  @override
  void initState() {
    super.initState();
    // 打开会话时任务已在运行 → 直接展开 (首帧无展开动画, 走直接滚动)
    _expanded = _isActive(widget);
  }

  @override
  void didUpdateWidget(PlanList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 任务运行中自动展开: 静止 → 活跃的瞬间展开面板;
    // 运行中用户手动收起后不再强制重开, 下一轮运行再自动展开
    final wasActive = _isActive(oldWidget);
    final isActive = _isActive(widget);
    if (isActive && !wasActive) {
      _lastCurrentIndex = -1; // 新一轮运行重新锚定当前步骤
      // 已展开时不能置 _expanding — AnimatedSize 尺寸无变化不播动画,
      // onEnd 永不触发, _expanding 会永久卡 true, 后续滚动跟随全部失效
      if (!_expanded) {
        _expanded = true;
        _expanding = true; // 等展开动画结束再滚动跟随
      }
    }
  }

  /// 当前步骤索引: 进行中优先, 否则第一个待办; 全部完成返回 -1
  int _currentIndex(List<PlanItem> plan) {
    for (var i = 0; i < plan.length; i++) {
      if (plan[i].status == TodoStatus.inProgress) return i;
    }
    for (var i = 0; i < plan.length; i++) {
      if (plan[i].status == TodoStatus.pending) return i;
    }
    return -1;
  }

  /// 面板是否"活跃": AI 正在回话, 或存在进行中步骤
  bool _isActive(PlanList w) =>
      w.isResponding || w.plan.any((p) => p.status == TodoStatus.inProgress);

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
      _expanding = _expanded; // 展开 → 等动画结束再滚; 收起 → 取消待滚动
      if (_expanded) _lastCurrentIndex = -1; // 手动展开同样定位当前步骤
    });
  }

  /// 展开态下当前步骤推进 → 列表自动滚动跟随 (进行中项保持在视野中央)。
  /// 展开动画进行中只记录索引, 等 onEnd 再滚 (基于最终布局, 停靠精确);
  /// 面板已稳定时下一帧直接滚。
  void _followCurrentStep(List<PlanItem> plan) {
    if (!_expanded) return;
    final idx = _currentIndex(plan);
    if (idx < 0 || idx == _lastCurrentIndex) return;
    _lastCurrentIndex = idx;
    if (_expanding) return;
    _scrollToRow(idx);
  }

  /// 滚动到指定步骤行 (postFrame: 等本帧布局完成后再读行锚点)
  void _scrollToRow(int idx) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _rowKeys[idx]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: AppDur.base,
        curve: AppEase.out,
      );
    });
  }

  /// 当前进行的任务文字 (inProgress 优先, 否则最近 pending, 否则全部完成)
  String _currentTaskText(List<PlanItem> plan) {
    final inProgress = plan.firstWhere(
      (p) => p.status == TodoStatus.inProgress,
      orElse: () => plan.firstWhere(
        (p) => p.status == TodoStatus.pending,
        orElse: () => plan.last,
      ),
    );
    return inProgress.title;
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final plan = widget.plan;
    if (plan.isEmpty) return const SizedBox.shrink();

    final completed = plan
        .where((p) => p.status == TodoStatus.completed)
        .length;
    final total = plan.length;
    final isDark = theme.brightness == Brightness.dark;
    // ★ 浮动面板必须完全不透明, 否会透出底层消息文字
    final cardBg = isDark ? AppColors.darkBg : AppColors.lightSurface;
    // 有进行中的项, 或 AI 正在工作 → 视为"活跃"
    final isActive =
        widget.isResponding ||
        plan.any((p) => p.status == TodoStatus.inProgress);
    // 全部完成且 AI 未在回话 → 完成态 (头部绿色全环 + "已全部完成")
    final isAllDone =
        total > 0 && completed == total && !widget.isResponding;
    // 当前步骤序号 (1 起); 全部完成时 _currentIndex 返回 -1 → 显示末步,
    // 避免 "第 0/N 步" (AI 收尾回话中步骤已全绿的过渡态)
    final currentIdx = _currentIndex(plan);
    final currentStep = currentIdx < 0 ? total : currentIdx + 1;

    // 当前步骤推进 → 挂滚动跟随 (展开态下)
    _followCurrentStep(plan);

    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        0,
      ),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        // 无边框 (用户偏好): 靠填充色 + 柔和阴影与底层消息区分。
        // 活跃态用一层 accent 淡影提示, 不再描边。
        boxShadow: [
          BoxShadow(
            color: (isActive ? AppColors.accent : Colors.black)
                .withValues(alpha: isActive ? 0.18 : 0.08),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      constraints: const BoxConstraints(maxHeight: 240),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 头部: 小圆圈进度 + 当前任务 + 折叠箭头 (单行)
          InkWell(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 2,
                vertical: 5,
              ),
              child: Row(
                children: [
                  // 小圆圈进度条 (完成态 = 全环绿色)
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            value: total == 0 ? 0 : completed / total,
                            strokeWidth: 4,
                            backgroundColor: theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.4),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              isActive ? AppColors.accent : AppColors.success,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: _kPlanRowHGap),
                  Text(
                    '$completed/$total',
                    style: TextStyle(
                      fontSize: AppTextSizes.label,
                      fontWeight: FontWeight.w600,
                      color: isAllDone
                          ? AppColors.success
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: _kPlanRowHGap),
                  // 收起时: 当前任务文字 (单行省略); 展开时改显 "第 N/M 步"
                  // (任务名已在列表行内, 头部不再重复); 完成态显示"已全部完成"
                  Expanded(
                    child: Text(
                      isAllDone
                          ? '已全部完成'
                          : _expanded
                          ? '第 $currentStep/$total 步'
                          : _currentTaskText(plan),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppTextSizes.caption,
                        color: isAllDone
                            ? AppColors.success
                            : isActive
                            ? AppColors.accent
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: _expanded ? 0.25 : 0,
                    duration: AppDur.fast,
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 展开后: 任务列表 (可滚动, 防止过长; 当前步骤自动滚动跟随)
          Flexible(
            child: AnimatedSize(
              duration: AppDur.base,
              curve: AppEase.inOut,
              // 展开动画结束 → 基于最终布局补滚动跟随 (收起动画结束则忽略)
              onEnd: () {
                if (!_expanding || !_expanded || !mounted) return;
                _expanding = false;
                _scrollToRow(_currentIndex(widget.plan));
              },
              child: _expanded
                  ? ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(
                        bottom: AppSpacing.sm,
                        left: AppSpacing.sm,
                        right: AppSpacing.sm,
                      ),
                      itemCount: plan.length,
                      itemBuilder: (ctx, i) => PlanRow(
                        key: _rowKeys.putIfAbsent(i, () => GlobalKey()),
                        index: i,
                        item: plan[i],
                        theme: theme,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}

/// 计划单行 (序号 + 状态图标 + 标题)
///
/// 三态可视区分: 完成 = 绿色对勾 + 划线变淡; 进行中 = 强调色实心点 +
/// 强调色容器底 + 左侧强调竖条 + 加粗 (当前步骤高亮);
/// 待办 = 灰色空心点。序号呼应「第几步/共几步」。
class PlanRow extends StatelessWidget {
  final int index;
  final PlanItem item;
  final ThemeData theme;

  const PlanRow({
    super.key,
    required this.index,
    required this.item,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final (icon, color, deco) = switch (item.status) {
      TodoStatus.completed => (
        Icons.check_circle_rounded,
        AppColors.success,
        TextDecoration.lineThrough,
      ),
      TodoStatus.inProgress => (
        Icons.radio_button_checked,
        AppColors.accent,
        TextDecoration.none,
      ),
      TodoStatus.pending => (
        Icons.radio_button_unchecked,
        theme.colorScheme.onSurfaceVariant,
        TextDecoration.none,
      ),
    };
    final isCurrent = item.status == TodoStatus.inProgress;
    return Container(
      // 测试定位当前步骤高亮行
      key: isCurrent ? const ValueKey('planRowActive') : null,
      margin: const EdgeInsets.symmetric(vertical: _kPlanRowVGap),
      padding: const EdgeInsets.symmetric(
        vertical: _kPlanRowVPad,
        horizontal: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: isCurrent ? AppColors.accentContainer : null,
        borderRadius: BorderRadius.circular(AppRadius.xs),
        border: isCurrent
            ? const Border(
                left: BorderSide(color: AppColors.accent, width: 2),
              )
            : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 步骤序号 (等宽右对齐, 弱化; 进行中时强调色)
          SizedBox(
            width: AppSpacing.lg,
            child: Text(
              '${index + 1}',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: AppTextSizes.caption,
                fontFamily: kMonoFont,
                color: isCurrent
                    ? AppColors.accent
                    : theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.7,
                      ),
              ),
            ),
          ),
          const SizedBox(width: _kPlanRowHGap),
          Icon(icon, size: 15, color: color),
          const SizedBox(width: _kPlanRowHGap),
          Expanded(
            child: Text(
              item.title,
              style: TextStyle(
                fontSize: AppTextSizes.label,
                height: 1.35,
                fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
                color: item.status == TodoStatus.completed
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.colorScheme.onSurface,
                decoration: deco,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 内联审批卡 — permission.requested 时插在聊天列表尾部
///
/// ★ wire 实测 (host bundle 2026-06-19, 规格 §11.2):
/// permission.requested 事件含 options[], 每个 option 自带 optionId+name+decision。
/// 用户选哪个 option, 就回传那个 optionId + decision。
/// (ExitPlanMode/switch_mode 不走此卡 — 按钮内嵌在 plan 卡片里)

class ScrollToBottomButton extends StatelessWidget {
  final VoidCallback onPressed;
  final bool hasNewContent;

  const ScrollToBottomButton({
    required this.onPressed,
    this.hasNewContent = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: onPressed,
      // opaque: 整个 40x40 圆钮都可命中 — deferToChild 下只有中间
      // 24x24 图标区能接住点击, 点边缘环会穿透到下面的消息列表
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: hasNewContent
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: hasNewContent
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant,
            width: hasNewContent ? 2 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 24,
              color: hasNewContent
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            if (hasNewContent)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: panelSurface(context),
                      width: 1.5,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Token 用量徽章 (compact, 等宽, 状态行副标题用)。
/// 格式: ↑1.2k ↓3.4k — ↑=输入(prompt), ↓=输出(completion)。
/// 数字: <1000 原值; >=1000 用 1.2k (>=100k 去小数, >=1M 用 M)。

class CompactMarkerPill extends StatelessWidget {
  final String label;
  final bool running;

  const CompactMarkerPill({required this.label, this.running = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.6,
            ),
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (running)
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              else
                Icon(
                  Icons.compress_outlined,
                  size: 12,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: AppTextSizes.caption,
                  fontWeight: FontWeight.w500,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 日期分组标签 (居中药丸形)
class DateSeparator extends StatelessWidget {
  final DateTime date;
  const DateSeparator({required this.date});

  String _format(DateTime d) {
    final now = DateTime.now();
    final yesterday = now.subtract(const Duration(days: 1));
    if (isSameDay(d, now)) return '今天';
    if (isSameDay(d, yesterday)) return '昨天';
    return '${d.month}月${d.day}日';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.6,
            ),
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Text(
            _format(date),
            style: TextStyle(
              fontSize: AppTextSizes.caption,
              fontWeight: FontWeight.w500,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// 消息头像 (AI: 渐变圆 + spark; 用户: 蓝色圆 + person)
class Avatar extends StatelessWidget {
  final String role; // 'user' | 'assistant'
  final ThemeData theme;

  const Avatar({required this.role, required this.theme});

  @override
  Widget build(BuildContext context) {
    final isUser = role == 'user';
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: isUser
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.accent, const Color(0xFF8B5CF6)],
              ),
        color: isUser ? AppColors.accent : null,
      ),
      child: Icon(
        isUser ? Icons.person_rounded : Icons.auto_awesome,
        size: 15,
        color: Colors.white,
      ),
    );
  }
}

/// 消息气泡
///
/// 用户: 强调色填充, 右对齐
/// AI: 透明面 + 左侧强调竖条 (开发者工具气质, 非圆胖聊天气泡)
/// 消息反馈类型 (赞/踩)
/// Markdown 文本按表格分段
