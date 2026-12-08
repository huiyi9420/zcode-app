import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../theme/app_design_tokens.dart';

/// 容器边框透明度 (与 CodeBlock 视觉一致)
const double _borderAlpha = 0.3;

/// 加载中指示器直径 (逻辑像素)
const double _spinnerSize = 20;

/// 加载中指示器线宽
const double _spinnerStroke = 2;

/// Mermaid 图渲染组件 — 离线内联 mermaid.min.js 的 WebView 方案。
///
/// 输入一段 mermaid 源码 (不含 ``` 围栏, 由调用方切分), 渲染成矢量图。
///
/// 设计取舍:
/// - **离线优先**: `assets/vendor/mermaid.min.js` (3.2MB) 经 rootBundle
///   读入后整段内联进 HTML 字符串, 走 `loadHtmlString` — 这样绕开
///   `loadHtmlString` 相对资源 baseUrl 无法解析的问题 (不引任何
///   外部 CDN/本地相对文件), 双端完全离线可用。资产只读一次,
///   静态缓存供同屏多张图复用。
/// - **主题**: 深色 → mermaid `dark` 主题; 浅色 → `default`。
///   `startOnLoad:false` + 手动 `mermaid.run`, 完成后经 JavascriptChannel
///   上报实际 SVG 高度, Dart 侧 setState 自适应高度 (WebView 内部
///   不滚动, 由外层列表统一滚动)。
/// - **失败回退**: JS 抛错 / 资产读取失败 / 超时未上报 → fallback
///   显示源码块 (与 CodeBlock 同款容器观感), 不影响其余内容阅读。
///
/// 双端通用 (webview_flutter), 无平台差异逻辑。
class MermaidView extends StatefulWidget {
  const MermaidView({super.key, required this.source});

  /// mermaid 源码 (不含围栏)
  final String source;

  /// mermaid.min.js 资产内容缓存 (进程内只读一次)
  static Future<String>? _jsCache;

  static Future<String> _loadMermaidJs() =>
      _jsCache ??= rootBundle.loadString('assets/vendor/mermaid.min.js');

  @override
  State<MermaidView> createState() => _MermaidViewState();
}

class _MermaidViewState extends State<MermaidView> {
  /// 渲染完成前的占位高度 (渲染后按上报高度收敛)
  static const double _defaultHeight = 280;

  /// 超时未上报高度即视为渲染失败 (老设备解析 3.2MB JS 较慢, 留足余量)
  static const Duration _renderTimeout = Duration(seconds: 8);

  WebViewController? _controller;
  double? _height;
  bool _failed = false;
  Timer? _timer;

  /// 最近一次渲染所用主题 (null = 尚未渲染), 供亮暗切换时判定重渲
  bool? _lastThemeDark;

  /// 渲染代际: source 变化/主题切换都会重启 [_init], 旧代异步回调
  /// (读资产/建 controller) 完成后若已过代, 直接丢弃, 防旧图覆盖新图
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    // 空源码不值得起 WebView, 直接走 fallback
    _failed = widget.source.trim().isEmpty;
    if (!_failed) _init();
  }

  @override
  void didUpdateWidget(covariant MermaidView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      // 源码变化 (同一位置复用实例): 重置后按新源码重渲
      _resetForRerender();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 亮暗主题切换 (Theme 变化触发): 图配色需随主题重渲,
    // 否则深色下残留浅色主题图 (首次回调时 _lastThemeDark 尚未
    // 落定, 由 _init 渲染时记录, 不在此重复启动)
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final last = _lastThemeDark;
    if (last != null && last != isDark) {
      _resetForRerender();
    }
  }

  /// 源码/主题变化共用的重置入口: 清状态并按当前条件重渲
  void _resetForRerender() {
    _timer?.cancel();
    _controller = null;
    _height = null;
    _failed = widget.source.trim().isEmpty;
    if (!_failed) _init();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller = null;
    super.dispose();
  }

  /// 异步装配: 读资产 → 组 HTML → 建 controller → 加载
  Future<void> _init() async {
    final gen = ++_generation;
    _timer?.cancel();
    _timer = Timer(_renderTimeout, () {
      if (mounted && _height == null) setState(() => _failed = true);
    });
    try {
      final js = await MermaidView._loadMermaidJs();
      if (!mounted || gen != _generation) return;
      final isDark = Theme.of(context).brightness == Brightness.dark;
      _lastThemeDark = isDark;
      final html = _buildHtml(widget.source, js, isDark);
      final controller = WebViewController()
        // 内联脚本必须放开 JS (Android 需 unrestricted)
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        // 透明底, 容器底色透出 (避免暗色下白闪)
        ..setBackgroundColor(Colors.transparent)
        // 仅放行初始 about:blank, 拦截图中一切外链跳转
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (req) => req.url == 'about:blank'
                ? NavigationDecision.navigate
                : NavigationDecision.prevent,
          ),
        )
        ..addJavaScriptChannel(
          'MermaidChannel',
          // JS→Dart 链路代际校验: 旧代 controller 在途的 'error'/高度
          // 消息不污染新代状态 (如误把重渲中的新图标成失败)
          onMessageReceived: (message) {
            if (gen != _generation) return;
            _onMessage(message);
          },
        );
      setState(() => _controller = controller);
      await controller.loadHtmlString(html);
    } catch (_) {
      // 资产读取失败 / WebView 不可用 → 回退源码块
      // (取消超时定时器, 与 'error' 消息路径一致, 避免 8s 后冗余 setState)
      if (gen != _generation) return; // 已过代, 由新代负责
      _timer?.cancel();
      if (mounted) setState(() => _failed = true);
    }
  }

  /// JS 侧上报: 数字 = 渲染后高度 (px); 'error' = 渲染失败
  void _onMessage(JavaScriptMessage message) {
    if (!mounted) return;
    if (message.message == 'error') {
      _timer?.cancel();
      setState(() => _failed = true);
      return;
    }
    final h = double.tryParse(message.message);
    if (h == null || h <= 0) return;
    _timer?.cancel();
    setState(() => _height = h);
  }

  /// 组装 HTML: 头 + mermaid.min.js + 尾 (占位符按段替换, JS 不经插值)
  static String _buildHtml(String source, String js, bool isDark) {
    // 防御: 内联脚本内容里出现 </script> 会截断 (当前版本无, 版本升级兜底)
    final safeJs = js.replaceAll('</script>', r'<\/script>');
    return _htmlHead.replaceFirst('__SRC__', _escapeHtml(source)) +
        safeJs +
        _htmlTail.replaceFirst('__THEME__', isDark ? 'dark' : 'default');
  }

  /// HTML 转义 (& 在前), 源码作为 div 文本节点嵌入, 浏览器解析后还原
  static String _escapeHtml(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  static const String _htmlHead = '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<style>
  html, body { margin: 0; padding: 0; background: transparent; }
  #mmd { display: flex; justify-content: center; }
</style>
</head>
<body>
<div id="mmd">__SRC__</div>
<script>
''';

  static const String _htmlTail = '''
</script>
<script>
(function () {
  var el = document.getElementById('mmd');
  var send = function (msg) {
    if (window.MermaidChannel) { window.MermaidChannel.postMessage(msg); }
  };
  var reported = false;
  var report = function () {
    var h = Math.ceil(el.getBoundingClientRect().height);
    // 首次上报即 0 高度 (空 SVG 等边界) → 视为渲染失败, 走源码回退;
    // resize 途中的瞬时 0 不误伤 (成功后只重报非 0 高度)
    if (h <= 0) {
      if (!reported) { fail(); }
      return;
    }
    reported = true;
    send(String(h));
  };
  var fail = function () { send('error'); };
  try {
    mermaid.initialize({
      startOnLoad: false,
      theme: '__THEME__',
      useMaxWidth: true,
      // mermaid 主题默认画白色底 (default 主题 background="#ffffff"),
      // 会与外层容器底色形成色差矩形 — 显式透明, 底色交给容器
      themeVariables: { background: 'transparent' }
    });
    mermaid.run({ nodes: [el] }).then(function () {
      report();
      // 旋转/宽度变化后重报高度, 保持自适应
      window.addEventListener('resize', report);
    }).catch(fail);
  } catch (e) {
    fail();
  }
})();
</script>
</body>
</html>
''';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_failed) return _fallback(theme);

    // 与 CodeBlock 同款容器观感, 内嵌 WebView
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: theme.brightness == Brightness.dark
            ? theme.colorScheme.surfaceContainerLowest
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: theme.dividerColor.withValues(alpha: _borderAlpha)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: _height ?? _defaultHeight,
        width: double.infinity,
        child: _controller == null
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: _spinnerSize,
                    height: _spinnerSize,
                    child: CircularProgressIndicator(
                      strokeWidth: _spinnerStroke,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Mermaid 图渲染中…',
                    style: TextStyle(
                      fontSize: AppTextSizes.caption,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              )
            : WebViewWidget(controller: _controller!),
      ),
    );
  }

  /// 渲染失败回退: 源码块 (等宽展示, 保持上下文可读)
  Widget _fallback(ThemeData theme) {
    final isEmpty = widget.source.trim().isEmpty;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: theme.brightness == Brightness.dark
            ? theme.colorScheme.surfaceContainerLowest
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: _borderAlpha),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isEmpty ? '（空 Mermaid 图）' : 'Mermaid 渲染失败, 显示源码',
            style: TextStyle(
              fontSize: AppTextSizes.caption,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (!isEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              widget.source,
              style: AppText.mono(
                context,
                size: AppTextSizes.monoSm,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
