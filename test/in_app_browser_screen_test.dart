// InAppBrowserScreen 测试 — 路由纯函数 + 统一链接分流 + 地址栏/标题/
// 加载流程/进度条显隐/PopScope 返回拦截。
//
// 背景: flutter_test 不会注册 webview_flutter 的 dart plugin (平台实现),
// WebViewPlatform.instance 为空 → 构造任何 WebViewController 都会命中
// PlatformWebViewController 工厂里的 assert。因此按官方测试钩子注入假的
// WebViewPlatform (子类继承拿到 token, 平台视图层不参与测试), 断言走
// 记录的 loadRequest 调用与手动驱动的页面回调。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'package:zcode_app/shared/theme/app_router.dart';
import 'package:zcode_app/shared/widgets/in_app_browser_screen.dart';

/// 记录 loadRequest 的假控制器 (继承拿 token, 只覆盖本屏用到的通道方法)
class _FakeController extends PlatformWebViewController {
  _FakeController(super.params) : super.implementation();

  /// 本屏发起的所有 loadRequest URI (断言跳转行为)
  final requests = <Uri>[];

  /// getTitle 返回值 (标题渲染测试用)
  String? title;

  /// 置 true 时 loadRequest 抛通道异常 (错误态测试用)
  bool throwOnLoad = false;

  /// canGoBack 通道返回值 — 可变, 驱动 PopScope 拦截分支的导航态同步
  /// (不能与父类方法 canGoBack() 同名, 字段重命名避开冲突)
  bool canGoBackValue = false;

  /// goBack 调用计数 (断言 Android 返回键拦截时回退 WebView 而非关页)
  int goBackCalls = 0;

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    if (throwOnLoad) {
      throw PlatformException(code: 'test_load_failure');
    }
    requests.add(params.uri);
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate platformNavigationDelegate,
  ) async {}

  @override
  Future<bool> canGoBack() async => canGoBackValue;

  @override
  Future<bool> canGoForward() async => false;

  @override
  Future<void> goBack() async {
    goBackCalls++;
  }

  @override
  Future<void> goForward() async {}

  @override
  Future<void> reload() async {}

  @override
  Future<String?> getTitle() async => title;
}

/// 假导航回调集线器: 记录本屏注册的页面回调, 测试手动触发
class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  NavigationRequestCallback? onNavigationRequest;
  PageEventCallback? onPageStarted;
  PageEventCallback? onPageFinished;
  ProgressCallback? onProgress;
  WebResourceErrorCallback? onWebResourceError;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {
    this.onNavigationRequest = onNavigationRequest;
  }

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {
    this.onPageStarted = onPageStarted;
  }

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {
    this.onPageFinished = onPageFinished;
  }

  @override
  Future<void> setOnProgress(ProgressCallback onProgress) async {
    this.onProgress = onProgress;
  }

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async {
    this.onWebResourceError = onWebResourceError;
  }
}

/// 假平台视图 widget (WebViewWidget 的落点, 测试里只占位)
class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// 假 WebViewPlatform: 三个工厂都返回本地 stub
class _FakeWebViewPlatform extends WebViewPlatform {
  _FakeController? controller;
  _FakeNavigationDelegate? delegate;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final c = _FakeController(params);
    controller = c;
    return c;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) {
    final d = _FakeNavigationDelegate(params);
    delegate = d;
    return d;
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) {
    return _FakeWebViewWidget(params);
  }
}

/// url_launcher 平台通道 (openLinkInApp 外开分支经 launchUrl 走它)
const _urlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');

void main() {
  late _FakeWebViewPlatform platform;

  setUp(() {
    platform = _FakeWebViewPlatform();
    WebViewPlatform.instance = platform;
    // mock url_launcher 通道: 无 handler 时 invokeMethod 的 Future 在
    // widget test 环境永不结算 (launchUrl 挂死 → 用例 10 分钟超时)。
    // 该通道方法名是 'launch', mock 返回 false → MethodChannel 实现把
    // false ?? false 透传 → launchUrl 返回 false (不抛) → openLinkInApp
    // 归 LinkOpenResult.externalFailed
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _urlLauncherChannel,
          (call) async => false,
        );
  });

  group('路由纯函数', () {
    test('browserRouteUrl: url 编码进 /browser 路由', () {
      expect(
        browserRouteUrl('https://zcode.z.ai/a?b=1'),
        '${AppRoutes.browser}?url=https%3A%2F%2Fzcode.z.ai%2Fa%3Fb%3D1',
      );
    });

    test('parseBrowserUrl: 空/非 http(s)/无 host → null', () {
      expect(parseBrowserUrl(null), isNull);
      expect(parseBrowserUrl(''), isNull);
      expect(parseBrowserUrl('   '), isNull);
      expect(parseBrowserUrl('ftp://host/x'), isNull);
      expect(parseBrowserUrl('mailto:a@b.c'), isNull);
      expect(parseBrowserUrl('file:///tmp/a'), isNull);
      expect(parseBrowserUrl('http://'), isNull);
      expect(parseBrowserUrl('https:///nohost'), isNull);
    });

    test('parseBrowserUrl: 无 scheme 补 https, http(s) 原样返回', () {
      expect(parseBrowserUrl('example.com'), Uri.parse('https://example.com'));
      expect(
        parseBrowserUrl(' news.ycombinator.com '),
        Uri.parse('https://news.ycombinator.com'),
      );
      expect(parseBrowserUrl('http://a.b'), Uri.parse('http://a.b'));
      expect(
        parseBrowserUrl('https://x.y/z?q=1'),
        Uri.parse('https://x.y/z?q=1'),
      );
    });
  });

  group('openLinkInApp 统一链接分流', () {
    testWidgets('http(s) → push /browser 站内打开; 无 scheme → notLink; 其他 scheme 外开', (
      tester,
    ) async {
      // 迷你 GoRouter: /home 提供 context, /browser 复用真实路由形态
      late BuildContext homeCtx;
      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, __) => Builder(
              builder: (ctx) {
                homeCtx = ctx;
                return const Scaffold(body: SizedBox());
              },
            ),
          ),
          GoRoute(
            path: AppRoutes.browser,
            builder: (_, s) => InAppBrowserScreen(
              initialUrl: s.uri.queryParameters['url'] ?? '',
            ),
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();

      // 无 scheme 相对路径 → notLink, 不导航 (交调用方处理文件语义)
      expect(
        await openLinkInApp(homeCtx, 'relative/path'),
        LinkOpenResult.notLink,
      );
      expect(find.byType(InAppBrowserScreen), findsNothing);

      // 其他 scheme → 系统外开 (测试环境无平台 handler → externalFailed)
      expect(
        await openLinkInApp(homeCtx, 'mailto:a@b.c'),
        LinkOpenResult.externalFailed,
      );
      expect(find.byType(InAppBrowserScreen), findsNothing);

      // http(s) → push 站内浏览器 (push 的 Future 待 pop 才结算, 不阻塞断言)
      final opened = openLinkInApp(homeCtx, 'https://x.test/a?b=1');
      await tester.pumpAndSettle();
      expect(find.byType(InAppBrowserScreen), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'https://x.test/a?b=1');

      // 关闭浏览器 → Future 结算 inAppBrowser, 栈恢复 home (push 保栈语义)
      await tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(InAppBrowserScreen), findsNothing);
      expect(await opened, LinkOpenResult.inAppBrowser);
    });
  });

  group('站内浏览器页', () {
    Widget host(String url) =>
        MaterialApp(home: InAppBrowserScreen(initialUrl: url));

    // 双层栈脚手架: home → push 浏览器页。浏览器实际总是被 push 进栈,
    // 而 maybePop 对首条 (isFirst) route 走 bubble 不 pop (SDK
    // navigator.dart 基类 popDisposition: isFirst ? bubble : pop),
    // 所以返回键行为必须在双层栈上驱动。
    Widget hostStack(String url) => MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.push(
                ctx,
                MaterialPageRoute(
                  builder: (_) => InAppBrowserScreen(initialUrl: url),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    /// 取浏览器页 PopScope 的 canPop。产品代码的 onPopInvokedWithResult
    /// 闭包把实例推断为 PopScope<Object>, 而 find.byType(PopScope) 查找
    /// PopScope<dynamic> → 匹配 0 个元素; 用 predicate 匹配任意实例化,
    /// 再经 dynamic 读字段 (PopScope 泛型不协变, 不能静态 cast)。
    bool canPopOf(WidgetTester tester) =>
        (tester.widget(find.byWidgetPredicate((w) => w is PopScope))
            as dynamic).canPop as bool;

    testWidgets('地址栏回填初始 URL 并自动加载', (tester) async {
      await tester.pumpWidget(host('https://example.com'));
      await tester.pump();

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'https://example.com');
      expect(
        platform.controller!.requests,
        [Uri.parse('https://example.com')],
      );
    });

    testWidgets('onPageFinished 后 getTitle 标题显示在 AppBar', (tester) async {
      await tester.pumpWidget(host('https://example.com'));
      await tester.pump();

      platform.controller!.title = 'Example 文档';
      platform.delegate!.onPageFinished?.call('https://example.com');
      await tester.pump();
      await tester.pump();

      expect(find.text('Example 文档'), findsOneWidget);
    });

    testWidgets('地址栏回车: 无 scheme 自动补 https 并跳转', (tester) async {
      await tester.pumpWidget(host('https://example.com'));
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'news.ycombinator.com');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      await tester.pump();

      expect(
        platform.controller!.requests.last,
        Uri.parse('https://news.ycombinator.com'),
      );
      // 地址栏回填规范化后的 URL
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'https://news.ycombinator.com');
    });

    testWidgets('页内导航回写地址栏; 编辑中不覆盖输入', (tester) async {
      await tester.pumpWidget(host('https://example.com'));
      await tester.pump();

      // 未聚焦: 页内导航同步地址栏
      platform.delegate!.onPageStarted?.call('https://next.example/page');
      await tester.pump();
      var field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'https://next.example/page');

      // 聚焦编辑中: 页内导航不打扰输入
      await tester.enterText(
        find.byType(TextField),
        'https://typing.example/x',
      );
      platform.delegate!.onPageStarted?.call('https://next2.example/page');
      await tester.pump();
      field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'https://typing.example/x');
    });

    testWidgets('非法初始链接 → 错误态; 改址后点重试恢复加载', (tester) async {
      await tester.pumpWidget(host(''));
      await tester.pump();

      expect(find.text('链接无效'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'https://ok.test');
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump();

      expect(platform.controller!.requests, [Uri.parse('https://ok.test')]);
      expect(find.text('重试'), findsNothing);
    });

    testWidgets('主框架加载失败 → 错误态; 重试精确加载失败页', (tester) async {
      await tester.pumpWidget(host('https://down.example'));
      await tester.pump();

      platform.delegate!.onWebResourceError?.call(
        const WebResourceError(
          errorCode: -2,
          description: 'net::ERR_NAME_NOT_RESOLVED',
          isForMainFrame: true,
          url: 'https://down.example/retry-target',
        ),
      );
      await tester.pump();

      expect(find.textContaining('页面加载失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump();

      // 重试目标是失败页 url (而非地址栏里的初始 URL)
      expect(
        platform.controller!.requests,
        [
          Uri.parse('https://down.example'),
          Uri.parse('https://down.example/retry-target'),
        ],
      );
    });

    testWidgets('loadRequest 通道异常 → 错误态', (tester) async {
      await tester.pumpWidget(host('https://example.com'));
      await tester.pump();
      // 初始加载已成功; 此后的加载抛通道异常
      platform.controller!.throwOnLoad = true;

      await tester.enterText(find.byType(TextField), 'https://boom.example');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('页面加载失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
    });

    testWidgets('自定义 scheme 导航拦截 (prevent), http(s) 放行', (tester) async {
      await tester.pumpWidget(host('https://example.com'));
      await tester.pump();

      final handler = platform.delegate!.onNavigationRequest;
      expect(handler, isNotNull);

      final custom = handler!.call(
        const NavigationRequest(url: 'weixin://dl/oauth', isMainFrame: true),
      );
      expect(custom, NavigationDecision.prevent);

      final http = handler.call(
        const NavigationRequest(
          url: 'https://example.com/deep',
          isMainFrame: true,
        ),
      );
      expect(http, NavigationDecision.navigate);

      // 拦截的导航不进入 loadRequest
      expect(
        platform.controller!.requests,
        [Uri.parse('https://example.com')],
      );
    });

    testWidgets('onProgress 驱动顶部线性进度条显隐', (tester) async {
      await tester.pumpWidget(host('https://example.com'));
      await tester.pump();

      // 加载中: 进度条渐显 (常驻布局只动 opacity), value 跟随回调。
      // byKey 定位进度条的渐隐层 — Material 树内还有其他 AnimatedOpacity
      final fade = find.byKey(const ValueKey('browserProgressFade'));
      platform.delegate!.onProgress?.call(50);
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(fade).opacity, 1);
      expect(
        tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        ).value,
        0.5,
      );

      // 加载完成: 进度条渐隐
      platform.delegate!.onPageFinished?.call('https://example.com');
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(fade).opacity, 0);
    });

    testWidgets('Android 返回键: 有 WebView 历史先回退页面, 无历史才关页', (
      tester,
    ) async {
      // try/finally 恢复而非 addTearDown: _verifyInvariants 在 testBody
      // 结束后立即检查 foundation debug 变量 (binding.dart), 挂到
      // tearDown 的恢复回调更晚执行, 会被抓到泄漏
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await tester.pumpWidget(hostStack('https://example.com'));
        await tester.pump();
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        // 模拟页内导航产生历史 → 导航态同步为可后退, PopScope 开始拦截
        // (先自证 push 生效, 再读 canPop — 区分「页面没进栈」与「断言失败」)
        platform.controller!.canGoBackValue = true;
        platform.delegate!.onPageStarted?.call('https://example.com/2');
        await tester.pump();
        await tester.pump();
        expect(find.byType(InAppBrowserScreen), findsOneWidget);
        expect(canPopOf(tester), isFalse);

        // 系统返回 → 拦截: 回退 WebView 历史而不关页 (maybePop 报告已处理)
        final navigator = tester.state<NavigatorState>(
          find.byType(Navigator).first,
        );
        expect(await navigator.maybePop(), isTrue);
        await tester.pump();
        expect(platform.controller!.goBackCalls, 1);
        expect(find.byType(InAppBrowserScreen), findsOneWidget);

        // 历史耗尽 → 放行, 系统返回关页 (回到 home)
        platform.controller!.canGoBackValue = false;
        platform.delegate!.onPageFinished?.call('https://example.com/2');
        await tester.pump();
        await tester.pump();
        expect(canPopOf(tester), isTrue);
        await navigator.maybePop();
        await tester.pumpAndSettle();
        expect(find.byType(InAppBrowserScreen), findsNothing);
        expect(find.text('open'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('iOS: 侧滑/返回不受拦截, 有 WebView 历史也直接关页', (
      tester,
    ) async {
      // 恢复时机说明同 Android 用例: try/finally 先于 _verifyInvariants
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await tester.pumpWidget(hostStack('https://example.com'));
        await tester.pump();
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        platform.controller!.canGoBackValue = true;
        platform.delegate!.onPageStarted?.call('https://example.com/2');
        await tester.pump();
        await tester.pump();
        // iOS 不拦截 (侧滑走系统手势直接关页, 不消费 WebView 历史)
        expect(find.byType(InAppBrowserScreen), findsOneWidget);
        expect(canPopOf(tester), isTrue);

        await tester
            .state<NavigatorState>(find.byType(Navigator).first)
            .maybePop();
        await tester.pumpAndSettle();
        expect(find.byType(InAppBrowserScreen), findsNothing);
        expect(platform.controller!.goBackCalls, 0);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
