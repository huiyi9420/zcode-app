import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show setEquals;

import '../../../providers/chat_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';
import 'chat_helpers.dart';
import 'thought_block.dart';
import 'tool_activity.dart';
import 'work_hint_words.dart';

typedef LiveExecutionPreview = ({
  IconData icon,
  String label,
  String detail,
  String? toolId,
  (int, int)? todoProgress,
  WorkHintKind hintKind,
});

enum _PreviewCue { page, search, check }

/// Select from actual events in this turn. A newer reply supersedes old
/// reasoning; the compact row never displays tool arguments or results.
LiveExecutionPreview? latestExecutionPreview(List<MessagePart> parts) {
  for (var i = parts.length - 1; i >= 0; i--) {
    switch (parts[i]) {
      case TextPart(:final text) when text.trim().isNotEmpty:
        return null;
      case ThoughtPart(:final text, :final durationMs, :final isStreaming):
        if (!(isStreaming ?? (durationMs == null))) continue;
        // Show the recent end of the fragment as it grows, not the same opening
        // words for the entire duration. Never split a Unicode character.
        final recent = text.characters.takeLast(72).toString();
        final line = recent.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (line.isEmpty) continue;
        return (
          icon: Icons.psychology_outlined,
          hintKind: WorkHintKind.thinking,
          label: '正在思考',
          detail: line,
          toolId: null,
          todoProgress: null,
        );
      case ToolPart(:final activity)
          when activity.isRunning &&
              !isPlanTool(activity) &&
              !isTodoTool(activity):
        return (
          hintKind: kindForWorkTool(
            activity.toolName,
            activity.input?['command'],
          ),
          icon: iconForTool(activity.toolName),
          label: activity.status == 'pendingApproval' ? '等待确认' : '调用工具',
          detail: formatToolName(activity.toolName),
          toolId:
              activity.status == 'pendingApproval' ||
                  activity.toolCallId.isEmpty
              ? null
              : activity.toolCallId,
          todoProgress: null,
        );
      case SubagentPart(:final isRunning, :final subagentType) when isRunning:
        return (
          icon: Icons.account_tree_outlined,
          hintKind: WorkHintKind.delegating,
          label: '子智能体运行中',
          detail: subagentType,
          toolId: null,
          todoProgress: null,
        );
      default:
        continue;
    }
  }
  return null;
}

LiveExecutionPreview? _currentTodoPreview(List<PlanItem> plan) {
  PlanItem? active;
  PlanItem? next;
  var done = 0;
  for (final item in plan) {
    switch (item.status) {
      case TodoStatus.completed:
        done++;
      case TodoStatus.inProgress:
        if (item.content.trim().isNotEmpty) active ??= item;
      case TodoStatus.pending:
        if (item.content.trim().isNotEmpty) next ??= item;
    }
  }
  final item = active ?? next;
  if (item == null) return null;
  return (
    hintKind: WorkHintKind.planning,
    icon: Icons.checklist,
    label: '待办 $done/${plan.length}',
    toolId: null,
    todoProgress: (done, plan.length),
    detail: item.content.characters
        .take(100)
        .toString()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim(),
  );
}

/// Monochrome desktop-style brain outline for the reasoning activity only.
class _ThinkingBrain extends CustomPainter {
  const _ThinkingBrain(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    // Lucide Brain (ISC), same 24×24 path as the desktop footer.
    // Notice: assets/vendor/lucide-brain-license.txt.
    final shape = Path()
      ..moveTo(12, 18)
      ..lineTo(12, 5)
      ..moveTo(15, 13)
      ..arcToPoint(const Offset(12, 9), radius: const Radius.circular(4.17))
      ..arcToPoint(const Offset(9, 13), radius: const Radius.circular(4.17))
      ..moveTo(17.598, 6.5)
      ..arcToPoint(
        const Offset(12, 5),
        radius: const Radius.circular(3),
        largeArc: true,
        clockwise: false,
      )
      ..arcToPoint(
        const Offset(6.402, 6.5),
        radius: const Radius.circular(3),
        largeArc: true,
        clockwise: false,
      )
      ..moveTo(17.997, 5.125)
      ..arcToPoint(
        const Offset(20.523, 10.895),
        radius: const Radius.circular(4),
      )
      ..moveTo(18, 18)
      ..arcToPoint(
        const Offset(20, 10.536),
        radius: const Radius.circular(4),
        largeArc: false,
        clockwise: false,
      )
      ..moveTo(19.967, 17.483)
      ..arcToPoint(
        const Offset(12, 18),
        radius: const Radius.circular(4),
        largeArc: true,
      )
      ..arcToPoint(
        const Offset(4.033, 17.483),
        radius: const Radius.circular(4),
        largeArc: true,
      )
      ..moveTo(6, 18)
      ..arcToPoint(const Offset(4, 10.536), radius: const Radius.circular(4))
      ..moveTo(6.003, 5.125)
      ..arcToPoint(
        const Offset(3.477, 10.895),
        radius: const Radius.circular(4),
        clockwise: false,
      );
    canvas.drawPath(
      shape,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThinkingBrain oldDelegate) => color != oldDelegate.color;
}

class TurnStatusLine extends StatefulWidget {
  final bool running;
  final bool interrupted;
  final bool failed;
  final int? workedMs;
  final DateTime? startedAt;
  final ThemeData theme;

  /// 折叠历史的展开态 (显示旋转箭头); null = 不作为折叠头
  final bool? expanded;
  final bool expandsUpward;
  final VoidCallback? onToggle;
  final LiveExecutionPreview? preview;
  final String? playfulHint;
  final String? statusOverride;

  const TurnStatusLine({
    super.key,
    required this.running,
    this.interrupted = false,
    this.failed = false,
    required this.workedMs,
    required this.startedAt,
    required this.theme,
    this.expanded,
    this.expandsUpward = false,
    this.onToggle,
    this.preview,
    this.playfulHint,
    this.statusOverride,
  });

  @override
  State<TurnStatusLine> createState() => TurnStatusLineState();
}

class TurnStatusLineState extends State<TurnStatusLine>
    with SingleTickerProviderStateMixin {
  Timer? _ticker;
  AnimationController? _cue;
  final Set<String> _seenTools = {};
  (int, int)? _lastTodoProgress;
  _PreviewCue? _activeCue;
  bool _reduceMotion = false;

  /// Track real events, not text changes or the timer. Initial paint is static;
  /// a recycled or reopened row must not flash an already visible tool.
  _PreviewCue? _observePreview(LiveExecutionPreview? preview) {
    if (preview == null) return null;
    final progress = preview.todoProgress;
    if (progress != null) {
      final previous = _lastTodoProgress;
      _lastTodoProgress = progress;
      if (previous != null &&
          previous.$2 == progress.$2 &&
          previous.$1 < progress.$1) {
        return _PreviewCue.check;
      }
    }
    final tool = preview.toolId;
    if (tool != null && _seenTools.add(tool)) {
      return switch (preview.icon) {
        Icons.description_outlined => _PreviewCue.page,
        Icons.search || Icons.travel_explore => _PreviewCue.search,
        _ => null,
      };
    }
    return null;
  }

  void _stopCue() {
    if (_activeCue == null) return;
    _activeCue = null;
    _cue?.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _stopCue();
  }

  @override
  void initState() {
    super.initState();
    _syncTicker();
    _observePreview(widget.preview);
  }

  @override
  void didUpdateWidget(covariant TurnStatusLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.running != widget.running ||
        oldWidget.startedAt != widget.startedAt) {
      _syncTicker();
    }
    final current = widget.preview;
    final effect = _observePreview(current);
    if (_reduceMotion ||
        widget.playfulHint == null ||
        !widget.running ||
        widget.interrupted ||
        current == null ||
        current.label == '等待确认') {
      _stopCue();
    } else if (effect != null) {
      _activeCue = effect;
      (_cue ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 340),
      )).forward(from: 0);
    } else if (oldWidget.preview?.icon != current.icon ||
        oldWidget.preview?.toolId != current.toolId) {
      _stopCue();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _cue?.dispose();
    super.dispose();
  }

  Widget _previewIcon(LiveExecutionPreview preview, Color color) {
    final Widget icon = preview.hintKind == WorkHintKind.thinking
        ? Center(
            child: CustomPaint(
              key: const ValueKey('desktop-thinking-brain'),
              size: const Size.square(16),
              painter: _ThinkingBrain(color),
            ),
          )
        : Icon(preview.icon, size: 16, color: color);
    final cue = _cue;
    if (cue == null || _activeCue == null || _reduceMotion) return icon;
    return AnimatedBuilder(
      animation: cue,
      child: icon,
      builder: (context, child) {
        final t = cue.value;
        final effect = _activeCue;
        if (t >= 1 || effect == null) return child!;
        final bump = math.sin(t * math.pi);
        const key = ValueKey('live-execution-icon-cue');
        return switch (effect) {
          _PreviewCue.page => Transform(
            key: key,
            alignment: Alignment.centerLeft,
            transform: Matrix4.identity()..rotateY(bump * 0.7),
            child: child,
          ),
          _PreviewCue.search => Transform.translate(
            key: key,
            offset: Offset(math.sin(t * math.pi * 2) * 2.2, 0),
            child: child,
          ),
          _PreviewCue.check => Transform.scale(
            key: key,
            scale: 0.85 + bump * 0.25,
            child: Icon(Icons.check, size: 16, color: color),
          ),
        };
      },
    );
  }

  /// 运行中且有起点 → 每秒跳动刷新 "工作中 X"
  void _syncTicker() {
    _ticker?.cancel();
    _ticker = null;
    if (widget.running && widget.startedAt != null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final ms =
        widget.workedMs ??
        (widget.running && widget.startedAt != null
            ? DateTime.now().difference(widget.startedAt!).inMilliseconds
            : null);
    final duration = ms != null ? formatWorkDuration(ms) : '';
    final label =
        widget.statusOverride ??
        (widget.running
            ? (duration.isEmpty ? '工作中' : '工作中 $duration')
            : '${widget.failed ? '执行失败' : (widget.interrupted ? '已停止' : '已工作')}${duration.isEmpty ? '' : ' $duration'}');

    final color = theme.colorScheme.onSurfaceVariant;
    final preview = widget.preview;
    return Semantics(
      button: widget.onToggle != null,
      expanded: widget.expanded,
      child: InkWell(
        onTap: widget.onToggle,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (preview != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 5),
                  child: Row(
                    key: const ValueKey('live-execution-preview'),
                    children: [
                      SizedBox(width: 22, child: _previewIcon(preview, color)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: preview.label,
                                style: TextStyle(
                                  color: theme.colorScheme.onSurface,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              TextSpan(text: '  ${preview.detail}'),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTextSizes.label,
                            color: color,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  if (widget.running) ...[
                    const ZWorkIndicator(),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      widget.playfulHint == null
                          ? label
                          : '$label · ${widget.playfulHint}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppTextSizes.label,
                        color: color,
                      ),
                    ),
                  ),
                  if (widget.expanded != null) ...[
                    const SizedBox(width: 4),
                    Icon(
                      widget.expandsUpward
                          ? (widget.expanded!
                                ? Icons.expand_more
                                : Icons.expand_less)
                          : (widget.expanded!
                                ? Icons.expand_more
                                : Icons.chevron_right),
                      size: 16,
                      color: color,
                    ),
                  ],
                ],
              ),
              if (preview != null) const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Visual reference: desktop ZCode cycles between a 3D particle cloud and Z.
/// No desktop assets, network requests, or font glyphs are required.
class ZWorkIndicator extends StatelessWidget {
  const ZWorkIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: 22,
          child: MediaQuery.disableAnimationsOf(context)
              ? CustomPaint(painter: _ZWorkPainter(color))
              : _AnimatedZWork(color),
        ),
      ),
    );
  }
}

class _AnimatedZWork extends StatefulWidget {
  const _AnimatedZWork(this.color);
  final Color color;

  @override
  State<_AnimatedZWork> createState() => _AnimatedZWorkState();
}

class _AnimatedZWorkState extends State<_AnimatedZWork>
    with SingleTickerProviderStateMixin {
  late final AnimationController _cycle;

  @override
  void initState() {
    super.initState();
    _cycle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 8000),
    )..repeat();
  }

  @override
  void dispose() {
    _cycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _ZWorkPainter(widget.color, _cycle));
}

class _ZWorkPainter extends CustomPainter {
  _ZWorkPainter(this.color, [this.cycle]) : super(repaint: cycle);
  final Color color;
  final Animation<double>? cycle;

  static final List<Offset> _letter = [
    for (var y = 0; y < 7; y++)
      for (var x = 0; x < 7; x++)
        if (y == 0 || y == 6 || x == 6 - y) Offset(4 + x * 2.3, 4 + y * 2.3),
  ];
  static final _cloud = [
    for (var i = 0; i < 38; i++)
      (
        latitude: math.acos(1 - 2 * (i + 0.5) / 38),
        longitude: i * math.pi * (3 - math.sqrt(5)),
      ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 22, size.height / 22);
    final paint = Paint()..color = color;
    final phase = cycle?.value;
    if (phase == null) {
      for (final dot in _letter) {
        canvas.drawCircle(dot, 0.82, paint);
      }
    } else {
      final amount = switch (phase) {
        < 0.48 => 0.0,
        < 0.68 => Curves.easeInOut.transform((phase - 0.48) / 0.20),
        < 0.84 => 1.0,
        _ => 1 - Curves.easeInOut.transform((phase - 0.84) / 0.16),
      };
      for (var i = 0; i < _cloud.length; i++) {
        final dot = _cloud[i];
        final phi = dot.longitude + phase * 6 * math.pi;
        final r = math.sin(dot.latitude);
        final depth = (1 + r * math.cos(phi)) / 2;
        final from = Offset(
          11 + 8 * r * math.sin(phi),
          11 + 8 * math.cos(dot.latitude),
        );
        final letterDot = i < _letter.length;
        final to = letterDot ? _letter[i] : from;
        final alpha =
            (0.20 + depth * 0.58) * (1 - amount) + (letterDot ? amount : 0);
        paint.color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
        canvas.drawCircle(Offset.lerp(from, to, amount)!, 0.72, paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ZWorkPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.cycle != cycle;
}

/// Diagnostics are built only when this turn's disclosure is open.
class WorkHistory extends StatefulWidget {
  final DisplayMessage message;
  final ThemeData theme;
  final bool defaultOpen;
  final WidgetBuilder? contentBuilder;
  final List<MessagePart> previewParts;
  final List<PlanItem> livePlan;
  final bool playfulWorkHints;
  final Set<WorkHintStyle> workHintStyles;

  const WorkHistory({
    super.key,
    required this.message,
    required this.theme,
    required this.defaultOpen,
    required this.contentBuilder,
    this.previewParts = const [],
    this.livePlan = const [],
    this.playfulWorkHints = false,
    this.workHintStyles = defaultWorkHintStyles,
  });

  @override
  State<WorkHistory> createState() => WorkHistoryState();
}

class WorkHistoryState extends State<WorkHistory> {
  bool? _userOpen;
  final _footerKey = GlobalKey();

  void _toggle(bool open, bool upwards) {
    setState(() => _userOpen = !open);
    if (!upwards) return;
    // Moving the details above the control adds height to this chat cell.
    // Reveal the footer if the user's tap moved it beyond the viewport.
    // No forced scrolling on stream updates or when reading older messages.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final footer = _footerKey.currentContext;
      if (footer == null || !footer.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          footer,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
    });
  }

  static const _rotationInterval = Duration(seconds: 18);
  WorkHintDeck _deck = WorkHintDeck();
  Timer? _hintTimer;
  (WorkHintKind, String?, (int, int)?, String?)? _hintEvent;
  String? _hint;

  bool get _isLive =>
      widget.message.isStreaming &&
      !widget.message.interrupted &&
      !widget.message.failed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncHint();
  }

  @override
  void didUpdateWidget(covariant WorkHistory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != widget.message.id ||
        !setEquals(oldWidget.workHintStyles, widget.workHintStyles)) {
      _deck = WorkHintDeck();
      _hintEvent = null;
    }
    _syncHint();
  }

  void _syncHint() {
    final enabled =
        _isLive &&
        widget.message.id != 'thinking_placeholder' &&
        widget.playfulWorkHints &&
        TickerMode.of(context) &&
        !widget.previewParts.whereType<ToolPart>().any(
          (p) => p.activity.status == 'pendingApproval',
        );
    if (!enabled) {
      _hintTimer?.cancel();
      _hintTimer = null;
      _hintEvent = null;
      _hint = null;
      return;
    }
    final latest =
        latestExecutionPreview(widget.previewParts) ??
        _currentTodoPreview(widget.livePlan);
    final event = (
      latest?.hintKind ?? WorkHintKind.working,
      latest?.toolId,
      latest?.todoProgress,
      latest?.hintKind == WorkHintKind.planning ? latest?.detail : null,
    );
    if (event != _hintEvent) {
      _hintEvent = event;
      _hint = _deck.next(event.$1, widget.workHintStyles);
      _hintTimer?.cancel();
      _hintTimer = null;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _hintTimer?.cancel();
      _hintTimer = null;
      return;
    }
    _hintTimer ??= Timer.periodic(_rotationInterval, (_) {
      if (!mounted || _hintEvent != event) return;
      setState(() {
        _hint = _deck.next(event.$1, widget.workHintStyles);
      });
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final builder = widget.contentBuilder;
    final open = builder != null && (_userOpen ?? widget.defaultOpen);
    final live = _isLive;
    final upwards = widget.theme.platform == TargetPlatform.iOS;
    final latest = live && (!open || upwards)
        ? latestExecutionPreview(widget.previewParts) ??
              _currentTodoPreview(widget.livePlan)
        : null;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (open && upwards) Builder(builder: builder),
          TurnStatusLine(
            key: _footerKey,
            running: widget.message.isStreaming,
            interrupted: widget.message.interrupted,
            failed: widget.message.failed,
            workedMs: widget.message.workedMs,
            startedAt: widget.message.turnStartedAt,
            theme: widget.theme,
            preview: latest,
            playfulHint: _hint,
            statusOverride: widget.message.id == 'thinking_placeholder'
                ? '正在确认桌面状态'
                : null,
            expanded: builder == null ? null : open,
            expandsUpward: upwards,
            onToggle: builder == null ? null : () => _toggle(open, upwards),
          ),
          if (open && !upwards) Builder(builder: builder),
        ],
      ),
    );
  }
}

/// 思考过程折叠块 (ZCode 风格: 可带耗时, 左侧发丝线, 弱化墨色)
