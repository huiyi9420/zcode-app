import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/services/island_metrics.dart';
import '../../../shared/theme/app_design_tokens.dart';

/// 聊天页顶部 Header (非连续式 AppBar)
///
/// **Android**: 三段式悬浮胶囊 — [左圆钮: 菜单] 12px [中间胶囊: 标题+状态行]
/// 弹性空隙 [右圆钮: 更多], 毛玻璃 44 高。
///
/// **iOS**: 瘦身常规行 — [菜单] 标题居中 [Git][更多] 无胶囊浮窗,
/// 行高压到 [iosBarHeight]; 上下文/用量不在头部展示, 由灵动岛
/// Live Activity 承载 (LiveActivityService), 完整明细走 [onOpenUsage]。
///
/// 纯展示 + 回调组件 (无 ref 依赖): 数据与动作均由 ChatScreen 组装传入。
class ChatFloatingHeader extends StatelessWidget
    implements PreferredSizeWidget {
  final String title;

  /// 上下文用量指示 (Android 中间胶囊状态行用; iOS 忽略 — 灵动岛承载)
  final Widget? contextIndicator;

  /// GLM 用量 pill (Android 中间胶囊状态行用; iOS 忽略)
  final Widget? usagePill;

  /// 返回按钮 (= 打开历史会话抽屉; 聊天页是根页面无上级可返回)
  final VoidCallback onMenuTap;

  /// 更多菜单 → 新对话 (跳回不带 task 的聊天页)
  final VoidCallback onNewChat;
  final VoidCallback? onOpenMore;

  /// 更多菜单 → 悬浮窗监视 (null = 非 Android, 菜单项隐藏)
  final VoidCallback? onOpenPip;

  /// Git 工具全屏页 (null = 不显示入口)
  final VoidCallback? onOpenGit;

  /// 更多菜单 → 项目文件树 (null = 菜单项隐藏; chat_screen 恒传, 预留门控缝)。
  final VoidCallback? onOpenFileTree;

  /// 更多菜单 → 设置页
  final VoidCallback onOpenSettings;

  /// 更多菜单 → 完整用量详情 (iOS 灵动岛数据在 App 内的入口;
  /// null = 不显示菜单项 — Android 头部胶囊已可点开)
  final Future<void> Function()? onOpenUsage;
  final Future<void> Function()? onOpenActivity;
  final VoidCallback? onOpenWorkflows;

  /// iOS 状态栏带能量条数据 (围绕硬件灵动岛两侧显示; null = 不显示能量带)
  final IslandGaugeData? islandGauge;

  const ChatFloatingHeader({
    super.key,
    required this.title,
    this.contextIndicator,
    this.usagePill,
    required this.onMenuTap,
    required this.onNewChat,
    this.onOpenMore,
    this.onOpenPip,
    this.onOpenGit,
    this.onOpenFileTree,
    required this.onOpenSettings,
    this.onOpenUsage,
    this.onOpenActivity,
    this.onOpenWorkflows,
    this.islandGauge,
  });

  /// 主体高度 (不含状态栏)。胶囊栏底边 = 状态栏 + barHeight;
  /// body 内部的 MediaQuery.padding.top 已含该值, Scaffold 之上的
  /// context 则只有状态栏, 两处混用会整体错位 (真机截图实证)。
  static const double barHeight = 64;

  /// iOS 瘦身按钮行高度 (HIG 44pt 触达最小值, 不再叠胶囊内边距)
  static const double iosBarHeight = 44;

  /// 当前平台头部实际总高 — ChatScreen 顶部占位/渐变高度统一引用此值。
  /// iOS = 按钮行 (能量条住在状态栏带, 不占额外高度); Android = 单胶囊行。
  static double get effectiveBarHeight =>
      Platform.isIOS ? iosBarHeight : barHeight;

  /// 三枚胶囊统一高度 (等高, 两侧宽度=高度 → 正圆)。48 而非 44:
  /// 中间胶囊两行内容 (标题+状态行) 在系统大字体下会撑过 44,
  /// 导致中间比两侧圆钮高一截 (真机截图实证), 48 留足余量。
  static const double pillHeight = 48;

  /// 平板断点 (pt, 窗口尺寸启发式): 最短边 >= 此值视为 iPad (Material 标准平板断点)。
  /// iPad 分屏 (Split View) 下窗口最短边可低于 600, 但其长边仍 >= 1000
  /// (现役 iPhone 长边 < 1000) → 长边超限同样视为 iPad。
  /// 已知局限: 极小分屏 (长边也 < 1000) 无法区分, 误判代价仅是显示一段
  /// 装饰性能量带 — 用量 chip 始终保留在菜单行, 无功能损失。
  static const double tabletShortestSideBreakpoint = 600;
  static const double tabletLongestSideBreakpoint = 1000;

  /// iPad 判定: 窗口尺寸启发式 (最短边 >= 600, 或分屏下长边 >= 1000)。
  /// 注: 不用 View.display (物理显示屏) — flutter_test 下 display 不跟随
  /// tester.view 覆写, MediaQuery.sizeOf 才是可测试且语义一致的通道。
  static bool _isTablet(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.shortestSide >= tabletShortestSideBreakpoint ||
        size.longestSide >= tabletLongestSideBreakpoint;
  }

  @override
  Size get preferredSize =>
      Size.fromHeight(Platform.isIOS ? iosBarHeight : barHeight);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 平台判定走 Theme (设备上与 dart:io 一致; widget 测试可用 theme.platform 驱动
    // iOS 分支 — dart:io 在测试宿主恒 false, 故尺寸相关逻辑须对约束自适应)
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
    // 本组件是聊天页状态栏样式的唯一来源 (非真正 AppBar, 需 AnnotatedRegion
    // 跟随主题切换状态栏图标亮度), 不能丢。
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: isIOS
          ? _buildIOSBar(context, isDark)
          : _buildAndroidPillRow(context, isDark),
    );
  }

  /// iOS: 实底头部 — 双能量环带包抱硬件灵动岛 (1.0.4 用户定稿):
  /// 沿比岛大一圈的胶囊轨道, 「上环抱」弧段 = 上下文占用 (带 token 数值),
  /// 「右下环抱」弧段 = 套餐 5h 余量 (带百分比), 两段合计覆盖整圈 → 视觉上
  /// 把整个岛包起来。岛尺寸 ≈126×37pt、上沿距屏 11pt (14 Pro~15 Pro 实测,
  /// 苹果无官方常量 — 按 DynamicIslandUtilities 的行业做法计算)。
  /// 点击环带 → 任务概览，长按 → 用量明细。头部实底不透明。App 退后台/锁屏后, 系统
  /// 灵动岛 (Live Activity) 自动接管 — Apple 无「前台向岛渲染」的 API。
  Widget _buildIOSBar(BuildContext context, bool isDark) {
    final theme = Theme.of(context);
    final inkColor = isDark ? AppColors.darkInk : Colors.black87;
    final padTop = MediaQuery.of(context).padding.top;
    final bg = theme.scaffoldBackgroundColor;
    final gauge = islandGauge;
    // iPad (显示屏最短边 >= 断点, 无硬件灵动岛) — 隐藏包抱岛带, 只留菜单行;
    // 用量 chip 仍保留在菜单行 (iPad 同样无后台 Live Activity, 这是唯一入口)。
    final isPad = ChatFloatingHeader._isTablet(context);
    return Container(
      color: bg,
      height: padTop + iosBarHeight,
      child: Column(
        children: [
          // 岛带本身占满状态栏带 (height: padTop); iPad/无数据隐藏时必须
          // 补等高占位 — 否则 Column start 对齐把菜单行顶到 y=0, 与
          // 状态栏 (iPad 仍有时间/电池) 重叠, 触达目标被系统 UI 压住。
          if (gauge != null &&
              !isPad &&
              IslandMetricsService.resolve(padTop) != null)
            ChatIslandBand(
              key: const ValueKey('chatHeaderIslandBand'),
              padTop: padTop,
              gauge: gauge,
              isDark: isDark,
              onOpenUsage: onOpenUsage,
              onOpenActivity: onOpenActivity,
            )
          else
            SizedBox(height: padTop),
          SizedBox(
            height: iosBarHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              child: Row(
                children: [
                  IconButton(
                    key: const ValueKey('chatHeaderPillLeft'),
                    icon: Icon(Icons.menu, size: 22, color: inkColor),
                    tooltip: '会话列表',
                    onPressed: onMenuTap,
                    visualDensity: VisualDensity.compact,
                  ),
                  Expanded(
                    // 标题无独立背景 (用户要求: 与整体设计语言一致)
                    child: Center(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppTextSizes.titleSm,
                          fontWeight: FontWeight.w600,
                          color: inkColor,
                        ),
                      ),
                    ),
                  ),
                  // 用量数值 chip (QQ音乐范式: 状态栏干净, 数值在菜单行;
                  // 点击 → 完整用量明细)
                  if (gauge != null)
                    GestureDetector(
                      key: const ValueKey('chatHeaderUsageChip'),
                      behavior: HitTestBehavior.opaque,
                      onTap: onOpenUsage,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                        ),
                        child: Text(
                          '${gauge.ctxText} · ${gauge.quotaText}',
                          style: TextStyle(
                            fontSize: AppTextSizes.caption,
                            fontFamily: kMonoFont,
                            color: inkColor.withValues(alpha: 0.75),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  if (onOpenGit != null)
                    IconButton(
                      icon: Icon(
                        Icons.account_tree_outlined,
                        size: 20,
                        color: inkColor,
                      ),
                      tooltip: 'Git 工具',
                      onPressed: onOpenGit,
                      visualDensity: VisualDensity.compact,
                    ),
                  IconButton(
                    key: const ValueKey('chatHeaderPillRight'),
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 22,
                      color: inkColor,
                    ),
                    tooltip: '更多',
                    onPressed: onOpenMore ?? () => _openMoreMenu(context),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Color _ctxGaugeColor(double ratio) {
    if (ratio >= 0.9) return AppColors.danger;
    if (ratio >= 0.7) return AppColors.warning;
    return AppColors.gaugeCtx;
  }

  static Color _quotaGaugeColor(double ratio) {
    if (ratio >= 0.9) return AppColors.danger;
    if (ratio >= 0.7) return AppColors.warning;
    return AppColors.gaugeQuota;
  }

  /// Android: 三段式悬浮胶囊行 (原有设计, 不变)。
  Widget _buildAndroidPillRow(BuildContext context, bool isDark) {
    final theme = Theme.of(context);
    // 不透明底: 深色沿用与输入框同色的 surfaceContainerHigh 色调、
    // 浅色沿用白色, 但把半透明底色在 surface 上混合成实色, 消息上滑
    // 时不再从胶囊底下透出 (鬼影)。原半透明底 (亮: 白 0.72; 暗:
    // surfaceContainerHigh 本身带透明度) 在内容滚过时会被透出的文字
    // 干扰, 故改为实色; 外观与之前基本一致。
    final bg = Color.alphaBlend(
      isDark
          ? theme.colorScheme.surfaceContainerHigh
          : Colors.white.withValues(alpha: 0.72),
      theme.colorScheme.surface,
    );
    final inkColor = isDark ? const Color(0xFFF7F8F8) : Colors.black;
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: barHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 左圆钮: 菜单 (= 打开会话列表抽屉); 48×48 正圆
              _GlassPill(
                key: const ValueKey('chatHeaderPillLeft'),
                bg: bg,
                child: IconButton(
                  icon: Icon(Icons.menu, size: 22, color: inkColor),
                  tooltip: '会话列表',
                  onPressed: onMenuTap,
                  style: IconButton.styleFrom(
                    foregroundColor: inkColor,
                    minimumSize: const Size(48, 48),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // 中间胶囊: 会话信息卡片 (标题 + 上下文/用量状态行)。
              // 贴左侧排列: Expanded 吃掉全部剩余空间, Align 让卡片在
              // 剩余空间内贴左且宽度贴内容 — 空隙只会出现在卡片与右圆钮
              // 之间 (Flexible+Spacer 的组合会把没用完的弹性配额堆到行尾,
              // 右圆钮就悬在半路了); 超长标题被钳到可用宽后省略。
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _GlassPill(
                    key: const ValueKey('chatHeaderPillCenter'),
                    bg: bg,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppTextSizes.titleSm,
                              fontWeight: FontWeight.w600,
                              height: 1.15, // 收紧行高, 两行内容塞进 48 高
                              color: inkColor,
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (contextIndicator != null) ...[
                                contextIndicator!,
                                const SizedBox(width: 6),
                              ],
                              if (usagePill != null) usagePill!,
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Git 工具入口胶囊 (null 不占位); 48×48 正圆
              if (onOpenGit != null) ...[
                _GlassPill(
                  bg: bg,
                  child: IconButton(
                    icon: Icon(
                      Icons.account_tree_outlined,
                      size: 20,
                      color: inkColor,
                    ),
                    tooltip: 'Git 工具',
                    onPressed: onOpenGit,
                    style: IconButton.styleFrom(
                      foregroundColor: inkColor,
                      minimumSize: const Size(48, 48),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              // 右圆钮: 更多菜单; 48×48 正圆
              _GlassPill(
                key: const ValueKey('chatHeaderPillRight'),
                bg: bg,
                child: IconButton(
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: 20,
                    color: inkColor,
                  ),
                  tooltip: '更多',
                  onPressed: onOpenMore ?? () => _openMoreMenu(context),
                  style: IconButton.styleFrom(
                    foregroundColor: inkColor,
                    minimumSize: const Size(48, 48),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 更多菜单 (风格对齐 ModeSelector 的 sheet: showDragHandle + 混合底色)
  void _openMoreMenu(BuildContext context) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      constraints: BoxConstraints(
        maxWidth: 640,
        minHeight:
            MediaQuery.of(context).size.height * AppSheet.minHeightFactor,
      ),
      showDragHandle: true,
      backgroundColor: Color.alphaBlend(
        theme.colorScheme.surfaceContainerHigh,
        theme.colorScheme.surfaceContainerLowest,
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('更多', style: theme.textTheme.titleMedium),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: const Text('新对话'),
                onTap: () {
                  Navigator.pop(ctx);
                  onNewChat();
                },
              ),
              if (onOpenFileTree != null)
                ListTile(
                  leading: const Icon(Icons.folder_open_rounded),
                  title: const Text('文件树'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenFileTree!();
                  },
                ),
              if (onOpenPip != null)
                ListTile(
                  leading: const Icon(Icons.picture_in_picture_alt_rounded),
                  title: const Text('悬浮窗监视'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenPip!();
                  },
                ),
              if (onOpenWorkflows != null)
                ListTile(
                  leading: const Icon(Icons.hub_outlined),
                  title: const Text('工作流与历史'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenWorkflows!();
                  },
                ),
              if (onOpenActivity != null)
                ListTile(
                  leading: const Icon(Icons.monitor_heart_outlined),
                  title: const Text('任务概览'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenActivity!();
                  },
                ),
              if (onOpenUsage != null)
                ListTile(
                  leading: const Icon(Icons.data_usage_outlined),
                  title: const Text('用量详情'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenUsage!();
                  },
                ),
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: const Text('设置'),
                onTap: () {
                  Navigator.pop(ctx);
                  onOpenSettings();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}

/// 单个悬浮胶囊: 圆角 + 不透明底, 无边框 (三段共用)。
/// BackdropFilter 结构保留, 但底色不透明后模糊不再可见 (后续可移除
/// 以省一层 backdrop 采样)。
/// 最小高度 48 (三段等高); 宽度贴内容 — 关键是容器不用 alignment
/// (alignment 会让 Container 撑满父给的宽松约束 → 中间胶囊变全宽的根因)。
/// 两侧 48×48 时半径钳到半高 → 正圆; 中间内容更高时按内容撑高。
class _GlassPill extends StatelessWidget {
  final Color bg;
  final Widget child;

  const _GlassPill({super.key, required this.bg, required this.child});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(32),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: ChatFloatingHeader.pillHeight,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(32),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// iOS 状态栏带能量条数据 (围绕硬件灵动岛显示)
class IslandGaugeData {
  /// 上下文占用比 0..1
  final double ctxRatio;

  /// 上下文已用 token 短文本 ("390k" / "--")
  final String ctxText;

  /// 套餐 5h 窗口占用比 0..1
  final double quotaRatio;

  /// 套餐百分比文本 ("10%")
  final String quotaText;

  const IslandGaugeData({
    required this.ctxRatio,
    required this.ctxText,
    required this.quotaRatio,
    required this.quotaText,
  });
}

/// 岛环描边宽 (pt) — painter 几何与 ChatIslandBand 定位偏移共用, 改一处须同步
/// (画布定位 = 环左上角 - ringGap - 描边宽; 画布尺寸 = 环 + 描边宽*2)
const double _kIslandRingStroke = 3;

/// 灵动岛包抱环: 胶囊轨道 (比岛大一圈) 上截取两段能量弧 —
/// 「上环抱」= 上下文 (从环左中点越过顶部到右中点), 「右下环抱」=
/// 套餐 (从右中点绕底部到左中点), 两段合计覆盖整圈轨道。
class _IslandRingPainter extends CustomPainter {
  final double ctxRatio;
  final double quotaRatio;
  final Color ctxColor;
  final Color quotaColor;
  final bool isDark;

  _IslandRingPainter({
    required this.ctxRatio,
    required this.quotaRatio,
    required this.ctxColor,
    required this.quotaColor,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 胶囊轨道几何: 中心线半径 = (画布 - 描边)/2 + 描边半宽 → 四向与岛
    // 的可见间距一致 (画布 = 岛 + 间距*2 + 描边)
    final r = (size.height - _kIslandRingStroke * 2) / 2 + _kIslandRingStroke;
    final hw = size.width / 2 - r; // 直段半长 (cap 圆心到端点)
    final cx = size.width / 2;
    final cy = size.height / 2;
    final capR = Rect.fromCircle(center: Offset(cx - hw, cy), radius: r);
    final capR2 = Rect.fromCircle(center: Offset(cx + hw, cy), radius: r);
    const pi = 3.14159265358979;

    // 连续闭合轨道: 左中点 → 上左角 → 上直线 → 上右角 → 右中点 →
    // 下右角 → 下直线 → 下左角 → 回左中点
    final track = Path()
      ..moveTo(cx - hw - r, cy)
      ..arcTo(capR, pi, pi / 2, false) // 左 cap: 180°→270° (左中→顶左, y 向下系)
      ..lineTo(cx + hw, cy - r) // 顶直线
      ..arcTo(capR2, -pi / 2, pi / 2, false) // 右 cap: 270°→360° (顶右→右中)
      ..arcTo(capR2, 0, pi / 2, false) // 右 cap: 0°→90° (右中→底右)
      ..lineTo(cx - hw, cy + r) // 底直线
      ..arcTo(capR, pi / 2, pi / 2, false) // 左 cap: 90°→180° (底左→左中)
      ..close();

    final metric = track.computeMetrics().first;
    final total = metric.length; // ≈ 半loop+半loop = 整圈
    final half = total / 2;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _kIslandRingStroke
      ..strokeCap = StrokeCap.round
      ..color = isDark
          ? Colors.white.withValues(alpha: 0.18)
          : Colors.black.withValues(alpha: 0.10);
    final ctxPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _kIslandRingStroke
      ..strokeCap = StrokeCap.round
      ..color = ctxColor;
    final quotaPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _kIslandRingStroke
      ..strokeCap = StrokeCap.round
      ..color = quotaColor;

    canvas.drawPath(track, trackPaint);
    // 上环抱: 轨道前半 (左中→顶→右中), 长度随上下文水位
    if (ctxRatio > 0) {
      canvas.drawPath(metric.extractPath(0, half * ctxRatio), ctxPaint);
    }
    // 右下环抱: 轨道后半 (右中→底→左中), 长度随套餐水位
    if (quotaRatio > 0) {
      canvas.drawPath(
        metric.extractPath(half, half + half * quotaRatio),
        quotaPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_IslandRingPainter old) =>
      old.ctxRatio != ctxRatio ||
      old.quotaRatio != quotaRatio ||
      old.ctxColor != ctxColor ||
      old.quotaColor != quotaColor ||
      old.isDark != isDark;
}

/// iOS 状态栏带: 围绕硬件灵动岛的包抱环 + 原生风格交互。
/// 按下 → 环放大 1.12 倍 (触觉反馈, 模拟系统岛按下的展开感);
/// 松开 → 弹出完整用量明细, 明细关闭后环缩回。
class ChatIslandBand extends StatefulWidget {
  final double padTop;
  final IslandGaugeData gauge;
  final bool isDark;
  final Future<void> Function()? onOpenUsage;
  final Future<void> Function()? onOpenActivity;

  const ChatIslandBand({
    super.key,
    required this.padTop,
    required this.gauge,
    required this.isDark,
    this.onOpenUsage,
    this.onOpenActivity,
  });

  @override
  State<ChatIslandBand> createState() => _ChatIslandBandState();
}

class _ChatIslandBandState extends State<ChatIslandBand>
    with SingleTickerProviderStateMixin {
  late final AnimationController _expand = AnimationController(
    vsync: this,
    duration: AppDur.fast, // 按下放大反馈 (hover/press 档)
    reverseDuration: AppDur.fast,
  );

  late final Animation<double> _scale = Tween(
    begin: 1.0,
    end: 1.12,
  ).animate(CurvedAnimation(parent: _expand, curve: AppEase.out));

  void _collapse() {
    if (_expand.isAnimating || _expand.value > 0) {
      _expand.reverse();
    }
  }

  bool _presenting = false;
  Future<void> _open(Future<void> Function()? action) async {
    if (_presenting) return;
    _presenting = true;
    try {
      await action?.call();
    } finally {
      _presenting = false;
      if (mounted) _collapse();
    }
  }

  @override
  void dispose() {
    _expand.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final gauge = widget.gauge;
    return ScaleTransition(
      scale: _scale,
      child: SizedBox(
        height: widget.padTop,
        width: double.infinity,
        child: LayoutBuilder(
          builder: (context, box) {
            // 岛几何: 按机型运行时解析 (iPhone 18 Pro 系岛宽 94.67pt,
            // 14Pro~17 为 125.33pt; 岛高 36.67、岛顶由安全区反推)。
            // 旧版写死 126×37/上沿 11 在 18 Pro Max 上环会外扩 30pt 飘出岛外。
            final m = IslandMetricsService.resolve(widget.padTop);
            final islandW = m?.width ?? IslandMetrics.wideIslandWidth;
            final islandH = m?.height ?? IslandMetrics.islandHeight;
            final islandTop =
                m?.top ??
                (widget.padTop - IslandMetrics.gapBelowIsland - islandH);
            // 环带间距 -1.5: 可见间隙 = ringGap + 4.5 (描边半宽+定位偏移) → 3pt 吸附
            const ringGap = -1.5;
            final ringW = islandW + ringGap * 2;
            final ringH = islandH + ringGap * 2;
            final side = (box.maxWidth - islandW) / 2; // 岛侧可用宽
            return Stack(
              clipBehavior: Clip.none,
              children: [
                // 整环: 胶囊轨道 + 两段能量弧 (上环抱/右下环抱)
                Positioned(
                  left: side - ringGap - _kIslandRingStroke,
                  top: islandTop - ringGap - _kIslandRingStroke,
                  child: CustomPaint(
                    size: Size(
                      ringW + _kIslandRingStroke * 2,
                      ringH + _kIslandRingStroke * 2,
                    ),
                    painter: _IslandRingPainter(
                      ctxRatio: gauge.ctxRatio.clamp(0.0, 1.0),
                      quotaRatio: gauge.quotaRatio.clamp(0.0, 1.0),
                      ctxColor: ChatFloatingHeader._ctxGaugeColor(
                        gauge.ctxRatio,
                      ),
                      quotaColor: ChatFloatingHeader._quotaGaugeColor(
                        gauge.quotaRatio,
                      ),
                      isDark: isDark,
                    ),
                  ),
                ),
                // 岛触控层: 手势精确覆盖硬件岛矩形 (环太细按不中; App 前台
                // 时系统不拦截岛区触摸, 按住岛 → 环放大+触觉反馈, 松开出明细)
                Positioned(
                  left: (box.maxWidth - islandW) / 2,
                  top: islandTop,
                  width: islandW,
                  height: islandH,
                  child: Semantics(
                    button: true,
                    label: '任务概览',
                    hint: '点按看任务，长按看用量',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (_) {
                        HapticFeedback.selectionClick();
                        if (!MediaQuery.disableAnimationsOf(context)) {
                          _expand.forward();
                        }
                      },
                      onTap: () =>
                          _open(widget.onOpenActivity ?? widget.onOpenUsage),
                      onLongPress: widget.onOpenUsage == null
                          ? null
                          : () => _open(widget.onOpenUsage),
                      onTapCancel: _collapse,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
