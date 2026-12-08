import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../theme/app_design_tokens.dart';
import '../theme/app_router.dart';
import 'app_empty_state.dart';

// ================================================================
// 路由纯函数 (供 router / message_bubble / mcp_tab / settings 复用)
// ================================================================

/// 构造站内浏览器路由 URL: `/browser?url=<encode>`。
String browserRouteUrl(String url) =>
    '${AppRoutes.browser}?url=${Uri.encodeComponent(url)}';

/// 解析地址输入/路由参数 → 可加载的 http(s) Uri。
///
/// - 无 scheme 自动补 `https://`
/// - 空 / 非 http(s) scheme / 无 host → 返回 null (非法链接)
Uri? parseBrowserUrl(String? raw) {
  final trimmed = (raw ?? '').trim();
  if (trimmed.isEmpty) return null;
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null) return null;
  final normalized = parsed.scheme.isEmpty
      ? Uri.tryParse('https://$trimmed')
      : parsed;
  if (normalized == null) return null;
  final scheme = normalized.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (normalized.host.isEmpty) return null;
  return normalized;
}

/// 地址栏聚焦态边框宽度 — 设计令牌无边框档, 屏内私有常量
/// (与仓库其他输入框 focusedBorder 惯例一致, 见 message_bubble/_showEditSheet)
const double _kFocusBorderWidth = 1.5;

/// [openLinkInApp] 的分流结果
enum LinkOpenResult {
  /// http(s) 链接 → 站内浏览器 (push 保栈, AppBar 可返回)
  inAppBrowser,

  /// 其他 scheme (mailto:/tel:/自定义) → 系统外开成功
  external,

  /// 系统外开失败 (无应用可处理) — 由调用方决定是否提示
  externalFailed,

  /// 非链接 (空输入 / 无 scheme / 解析失败) — 交调用方自行处理。
  /// 另外 http(s) 但调用方传入的 [BuildContext] 已卸载时同样归此值
  /// (放弃打开, 与「非链接」对调用方的效果一致: 什么都没发生)
  notLink,
}

/// 统一链接分流: http(s) → 站内浏览器; 其他带 scheme 链接 → 系统外开;
/// 无 scheme / 解析失败 → [LinkOpenResult.notLink]。
///
/// 收敛 message_bubble / mcp_tab / settings / file_preview 各入口的分流
/// 拷贝, 新增入口一律走这里。file:// 与无 scheme 的相对路径属文件预览
/// 语义, 由调用方先行拦截, 不在本函数范围。
Future<LinkOpenResult> openLinkInApp(BuildContext context, String url) async {
  final trimmed = url.trim();
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    if (!context.mounted) return LinkOpenResult.notLink;
    await context.push(browserRouteUrl(trimmed));
    return LinkOpenResult.inAppBrowser;
  }
  if (trimmed.isEmpty) return LinkOpenResult.notLink;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme.isEmpty) return LinkOpenResult.notLink;
  try {
    // url_launcher 6.x 失败时「返回 false 或抛异常」两种形态都要兜住
    // (MethodChannel 实现: invokeMethod('launch') 结果 ?? false, 不抛)
    final launched = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );
    return launched ? LinkOpenResult.external : LinkOpenResult.externalFailed;
  } catch (_) {
    // 无可处理的应用 (或平台通道异常)
    return LinkOpenResult.externalFailed;
  }
}

// ================================================================
// 站内浏览器页
// ================================================================

/// 站内浏览器页 — WebView 内容区 + AppBar 内可编辑地址栏 + 底部工具条。
///
/// go_router query 参数: `url` (必填, 初始地址; 无 scheme 自动补 https://)。
/// 深/浅主题自适应; 主框架加载失败显示错误态可重试; 非 http(s) 链接
/// 不会进入此页 (各入口在外部已分流)。
class InAppBrowserScreen extends StatefulWidget {
  /// 初始地址 (原始字符串)
  final String initialUrl;

  const InAppBrowserScreen({super.key, required this.initialUrl});

  @override
  State<InAppBrowserScreen> createState() => _InAppBrowserScreenState();
}

class _InAppBrowserScreenState extends State<InAppBrowserScreen> {
  late final TextEditingController _address;
  final FocusNode _addressFocus = FocusNode();

  late final WebViewController _controller;

  /// 当前页标题 (onPageFinished 后经 getTitle 读回), 无则回落到域名
  String? _title;

  /// 加载进度 0~1; null = 无进行中的加载 (进度条隐藏)
  double? _progress;

  /// 非 null = 错误态 (不透明遮罩覆盖内容区, WebView 保持挂载)
  String? _errorText;

  /// 主框架加载失败的那一页 (WebResourceError.url) — 错误态重试的精确目标,
  /// 页内导航后地址栏文本可能滞后, 不能拿地址栏当重试源
  Uri? _lastFailedUrl;

  /// 当前展示的 URI (Safari 外开 / 重试共用)
  Uri? _currentUri;

  bool _canBack = false;
  bool _canForward = false;

  @override
  void initState() {
    super.initState();
    _address = TextEditingController(text: widget.initialUrl);
    final initial = parseBrowserUrl(widget.initialUrl);
    _currentUri = initial;
    if (initial == null) {
      // 路由参数非法: 直接错误态, 用户可在地址栏改址后重试
      _errorText = '链接无效';
    }

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
        NavigationDelegate(
          // 自定义 scheme (OAuth 回跳如 weixin://、zcode://) WebView 内无法
          // 加载, 一律拦截并转系统处理; http(s) 放行
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            final scheme = uri?.scheme.toLowerCase() ?? '';
            if (uri != null &&
                scheme.isNotEmpty &&
                scheme != 'http' &&
                scheme != 'https') {
              unawaited(_openExternalUri(uri));
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (url) {
            // 页面已销毁时早退: dispose 后的 TextEditingController 再赋值会
            // 命中 ChangeNotifier 的 used-after-dispose 断言 (pop 与回调竞态)
            if (!mounted) return;
            _currentUri = Uri.tryParse(url);
            setState(() {
              _title = null; // 新页加载中, 标题回落到域名
              _errorText = null;
              _progress = 0;
              _lastFailedUrl = null;
            });
            // 地址栏跟随页内导航 (用户正在编辑时不打扰)
            if (!_addressFocus.hasFocus) {
              _address.text = url;
            }
            unawaited(_syncNavState());
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _progress = null);
            unawaited(_refreshTitle());
            unawaited(_syncNavState());
          },
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
          onWebResourceError: (e) {
            // 仅主框架错误判定整页失败 (子资源失败不打扰)
            if (e.isForMainFrame == true && mounted) {
              setState(() {
                _errorText = '页面加载失败 (${e.errorCode})';
                _progress = null;
                _lastFailedUrl = parseBrowserUrl(e.url);
              });
            }
          },
        ),
      );

    if (initial != null) {
      unawaited(_load(initial));
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  /// 统一加载入口 — 通道异常 (平台未就绪等) 落到错误态, 不裸 await。
  /// 调用方负责先清状态 (setState), 避免 initState 场景提前触发 setState。
  Future<void> _load(Uri uri) async {
    try {
      await _controller.loadRequest(uri);
      await _syncNavState();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = '页面加载失败 ($e)';
        _progress = null;
      });
    }
  }

  /// 刷新后退/前进可用态 (canGoBack/canGoForward 为异步通道调用)
  Future<void> _syncNavState() async {
    try {
      final back = await _controller.canGoBack();
      final forward = await _controller.canGoForward();
      if (!mounted) return;
      setState(() {
        _canBack = back;
        _canForward = forward;
      });
    } catch (_) {
      // 平台未就绪 (模拟器/测试环境) 时保持默认态
    }
  }

  /// 页面加载完成后读回 <title> 显示在 AppBar
  Future<void> _refreshTitle() async {
    try {
      final t = await _controller.getTitle();
      if (mounted && t != null && t.isNotEmpty) {
        setState(() => _title = t);
      }
    } catch (_) {
      // 平台未就绪时忽略, 标题保持域名回落
    }
  }

  /// 用系统浏览器打开指定 URI (无处理程序时静默忽略)
  Future<void> _openExternalUri(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // 无可处理的应用时静默忽略
    }
  }

  /// 地址栏回车: 解析 → 加载; 非法输入用 SnackBar 提示, 不动当前内容
  Future<void> _go(String input) async {
    final uri = parseBrowserUrl(input);
    if (uri == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('链接无效, 请输入完整网址'),
            duration: Duration(seconds: 1),
          ),
        );
      return;
    }
    _address.text = uri.toString();
    _addressFocus.unfocus();
    _currentUri = uri;
    setState(() {
      _title = null;
      _errorText = null;
      // 用户主动换址: 旧失败地址不再作为重试目标 (通道加载抛异常时
      // onPageStarted 不会触发清空, 不清会导致重试误回上一失败页)
      _lastFailedUrl = null;
    });
    await _load(uri);
  }

  /// 错误态重试: 优先精确重试失败页 (WebResourceError.url), 无失败地址
  /// (初始链接非法) 才回落到重新解析地址栏输入
  void _retry() {
    final failed = _lastFailedUrl;
    if (failed != null) {
      _lastFailedUrl = null;
      _currentUri = failed;
      setState(() {
        _title = null;
        _errorText = null;
      });
      unawaited(_load(failed));
      return;
    }
    final uri = parseBrowserUrl(_address.text);
    if (uri == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('链接无效, 请输入完整网址'),
            duration: Duration(seconds: 1),
          ),
        );
      return;
    }
    _currentUri = uri;
    setState(() {
      _title = null;
      _errorText = null;
    });
    unawaited(_load(uri));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Android 系统返回先回退 WebView 历史, 无历史才关闭页面;
    // iOS 保持系统惯例 (返回/侧滑直接关闭, 侧滑手势不受阻)
    final interceptBack =
        defaultTargetPlatform == TargetPlatform.android && _canBack;
    return PopScope(
      canPop: !interceptBack,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_controller.goBack());
        unawaited(_syncNavState());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _title ?? _currentUri?.host ?? '浏览器',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(
              AppTouch.comfortable + AppSpacing.xs,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              child: _buildAddressField(cs),
            ),
          ),
        ),
        body: Column(
          children: [
            // 顶部线性进度 — 只动 opacity, 常驻布局不跳动
            // (key 供测试定位: Material 组件树内还有其他 AnimatedOpacity 实例)
            AnimatedOpacity(
              key: const ValueKey('browserProgressFade'),
              opacity: _progress != null ? 1 : 0,
              duration: AppDur.fast,
              curve: AppEase.out,
              child: LinearProgressIndicator(
                value: _progress ?? 0,
                color: AppColors.accent,
                backgroundColor: Colors.transparent,
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  // WebView 常驻挂载 — 错误态只加不透明遮罩覆盖其上,
                  // 导航栈/页面状态不丢, 重试无需重建平台视图
                  WebViewWidget(controller: _controller),
                  if (_errorText != null)
                    Positioned.fill(
                      child: ColoredBox(
                        color: theme.scaffoldBackgroundColor,
                        child: _buildError(),
                      ),
                    ),
                ],
              ),
            ),
            _buildToolbar(theme),
          ],
        ),
      ),
    );
  }

  /// AppBar 内可编辑地址栏 (mono 风格, 回车跳转)
  Widget _buildAddressField(ColorScheme cs) {
    return TextField(
      controller: _address,
      focusNode: _addressFocus,
      textInputAction: TextInputAction.go,
      keyboardType: TextInputType.url,
      autocorrect: false,
      enableSuggestions: false,
      style: AppText.mono(
        context,
        size: AppTextSizes.monoSm,
        color: cs.onSurface,
      ),
      cursorColor: AppColors.accent,
      onSubmitted: _go,
      decoration: InputDecoration(
        hintText: '输入网址',
        hintStyle: AppText.mono(
          context,
          size: AppTextSizes.monoSm,
          color: cs.onSurfaceVariant,
        ),
        prefixIcon: Icon(
          Icons.link_rounded,
          size: 16,
          color: cs.onSurfaceVariant,
        ),
        isDense: true,
        filled: true,
        fillColor: cs.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: const BorderSide(
            color: AppColors.accent,
            width: _kFocusBorderWidth,
          ),
        ),
      ),
    );
  }

  /// 加载失败/无效链接错误态 (含重试)
  Widget _buildError() {
    return AppEmptyState(
      icon: Icons.public_off_rounded,
      title: _errorText ?? '加载失败',
      subtitle: '请检查网络或地址后重试',
      actionLabel: '重试',
      actionIcon: Icons.refresh_rounded,
      onAction: _retry,
      iconTint: AppColors.danger,
    );
  }

  /// 底部工具条: 后退/前进/刷新/系统浏览器打开
  Widget _buildToolbar(ThemeData theme) {
    final cs = theme.colorScheme;
    final externalLabel =
        defaultTargetPlatform == TargetPlatform.iOS ? 'Safari' : '浏览器';
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(
          top: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Row(
            children: [
              IconButton(
                tooltip: '后退',
                onPressed: _canBack
                    ? () {
                        unawaited(_controller.goBack());
                        unawaited(_syncNavState());
                      }
                    : null,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              IconButton(
                tooltip: '前进',
                onPressed: _canForward
                    ? () {
                        unawaited(_controller.goForward());
                        unawaited(_syncNavState());
                      }
                    : null,
                icon: const Icon(Icons.arrow_forward_rounded),
              ),
              IconButton(
                tooltip: '刷新',
                onPressed: () => unawaited(_controller.reload()),
                icon: const Icon(Icons.refresh_rounded),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _currentUri == null
                    ? null
                    : () => unawaited(_openExternalUri(_currentUri!)),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(externalLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
