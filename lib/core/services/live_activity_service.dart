import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../data/models/glm_quota.dart';
import '../logging/app_logger.dart';

/// iOS 灵动岛 Live Activity 服务 — 双模监视:
/// - 空闲: 上下文/套餐用量摘要 (紧凑态=环+百分比)
/// - 任务运行中: 任务名 + 最新流式输出尾部 (实时刷新), 点击深链直达会话页
///
/// App 在前台时系统隐藏本 App 的岛内容 — 前台的围绕岛展示由
/// ChatFloatingHeader 的岛延伸胶囊承担; 本服务负责后台态 (岛+锁屏)。
/// Android / iOS < 16.1 全部 no-op (桥侧 #available 双保险)。
class LiveActivityService {
  static const _channel = MethodChannel('app/live_activity');

  static bool _started = false;
  static String? _lastKey;
  static DateTime _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
  static Timer? _flushTimer;
  static Map<String, Object>? _pending;

  /// 深链回调: 灵动岛被点击时由 main.dart 接到路由 (避免 core→shared 反向依赖)。
  static void Function(String url)? onOpenUrl;

  /// 仅用于无登录凭据时验证灵动岛渲染: --dart-define=DEMO_LIVE_ACTIVITY=true
  static const bool _demoMode = bool.fromEnvironment('DEMO_LIVE_ACTIVITY');

  /// 进度文本节流间隔 (流式 delta 高频到达, ActivityKit 按秒级合并足够)
  static const _throttle = Duration(milliseconds: 900);

  static void init() {
    if (!Platform.isIOS) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openURL') {
        final url = (call.arguments as Map?)?['url'] as String? ?? '';
        if (url.startsWith('zcode://')) {
          onOpenUrl?.call(url);
        }
      }
      return null;
    });
    // 跨启动清理: 上一条进程可能留有活动而 _started 已随进程丢失 —
    // 不清会堆叠 (锁屏叠卡片/岛降级 minimal 的根因)
    unawaited(_clearStaleActivities());
    if (_demoMode) {
      unawaited(_runDemo());
    }
  }

  static Future<void> _clearStaleActivities() async {
    try {
      await _channel.invokeMethod('clearAll');
      _started = false;
      _lastKey = null;
    } on MissingPluginException {
      // 桥未就绪 (旧构建), 静默降级
    } on PlatformException {
      // 清理失败不致命 (可能无活动)
    }
  }

  /// 演示序列: 模拟任务流式输出 — 活动启动后每 2.2s 推进一行进度,
  /// 灵动岛紧凑态/锁屏横幅随之实时刷新 (录屏验证用, release 构建不触发)。
  static Future<void> _runDemo() async {
    await Future<void>.delayed(const Duration(seconds: 4));
    const lines = <String>[
      '→ 分析 lib/core/relay 协议层…',
      '✓ HMAC 握手参数校验通过',
      '→ 生成 Darwin 通知分支…',
      '✓ 灵动岛桥接 (LiveActivityBridge) 完成',
      '→ 汇总适配报告, 生成 diff…',
    ];
    const usage = (input: 43210, output: 1200, max: 200000);
    await _push(
      taskName: '演示任务 · 灵动岛',
      progressText: lines.first,
      isRunning: true,
      deepLink: 'zcode://usage',
      usage: usage,
      quota: null,
    );
    for (var i = 1; i < lines.length; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      await _push(
        taskName: '演示任务 · 灵动岛',
        progressText: lines.take(i + 1).join('\n'),
        isRunning: true,
        deepLink: 'zcode://usage',
        usage: (input: 43210 + i * 900, output: 1200 + i * 300, max: 200000),
        quota: null,
      );
    }
  }

  /// 同步监视状态到灵动岛 (由 ChatScreen 在状态变化时调用)。
  /// [taskName] 会话标题; [progressText] 最新流式输出尾部; [isRunning] 任务运行中;
  /// [taskRoute] 任务会话的路由 (如 /chat?workspace=..&task=..), 岛点击直达。
  static Future<void> syncTask({
    required String taskName,
    required String progressText,
    required bool isRunning,
    required String taskRoute,
    ({int input, int output, int max})? usage,
    GlmQuota? quota,
  }) async {
    if (!Platform.isIOS) return;
    final deepLink = 'zcode://open$taskRoute';
    await _push(
      taskName: taskName,
      progressText: progressText,
      isRunning: isRunning,
      deepLink: deepLink,
      usage: usage,
      quota: quota,
    );
  }

  static Future<void> stop() async {
    if (!Platform.isIOS || !_started) return;
    _started = false;
    _lastKey = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _pending = null;
    try {
      await _channel.invokeMethod('stop');
    } on MissingPluginException {
      // ignore — 桥不可用时无需清理
    } on PlatformException {
      // ignore — 活动可能已被系统清除
    }
  }

  // ── 内部: 节流推送 ──────────────────────────────────────────

  static Future<void> _push({
    required String taskName,
    required String progressText,
    required bool isRunning,
    required String deepLink,
    required ({int input, int output, int max})? usage,
    required GlmQuota? quota,
  }) async {
    final ctx = usage;
    final ratio =
        ctx != null && ctx.max > 0 ? (ctx.input / ctx.max).clamp(0.0, 1.0) : 0.0;
    final ctxText = ctx != null && ctx.input > 0 ? _fmt(ctx.input) : '--';
    final five = quota?.fiveHourTier?.utilization ?? 0;
    final weekly = quota?.weeklyTier?.utilization ?? 0;

    final args = <String, Object>{
      'taskName': taskName,
      'progressText': progressText,
      'isRunning': isRunning,
      'deepLink': deepLink,
      'contextRatio': ratio,
      'contextText': ctxText,
      'fiveHourPct': five,
      'weeklyPct': weekly,
    };

    // 值未变化直接跳过
    final key = '$taskName|$isRunning|$ctxText|$five|$weekly|${progressText.hashCode}';
    if (key == _lastKey) return;

    final now = DateTime.now();
    final sinceLast = now.difference(_lastPush);
    if (sinceLast < _throttle) {
      // 节流窗内: 暂存, 到期只推最新一份 (流式高频下丢弃中间态)
      _pending = args;
      _flushTimer ??= Timer(_throttle - sinceLast, () {
        _flushTimer = null;
        final p = _pending;
        _pending = null;
        if (p != null) unawaited(_send(p));
      });
      return;
    }
    unawaited(_send(args));
  }

  static Future<void> _send(Map<String, Object> args) async {
    _lastPush = DateTime.now();
    final key =
        '${args['taskName']}|${args['isRunning']}|${args['contextText']}|'
        '${args['fiveHourPct']}|${args['weeklyPct']}|'
        '${(args['progressText'] as String?)?.hashCode}';
    _lastKey = key;
    try {
      if (!_started) {
        final ok = await _channel.invokeMethod<bool>('start', args);
        _started = ok == true;
      } else {
        await _channel.invokeMethod('update', args);
      }
    } on MissingPluginException {
      _started = false; // 桥未就绪 (旧构建), 静默降级
    } on PlatformException catch (e) {
      appLog.w('[LiveActivity] 同步失败: ${e.message}');
    }
  }

  /// 与 ContextLengthIndicator 一致的 token 短文本 (供头部能量条复用)
  static String formatTokens(int n) => _fmt(n);

  /// 与 ContextLengthIndicator 一致的 token 短文本
  static String _fmt(int n) {
    if (n < 1000) return '$n';
    if (n < 1000000) {
      final k = n / 1000;
      return k >= 100 ? '${k.toStringAsFixed(0)}k' : '${k.toStringAsFixed(1)}k';
    }
    final m = n / 1000000;
    return m >= 100 ? '${m.toStringAsFixed(0)}M' : '${m.toStringAsFixed(1)}M';
  }
}
