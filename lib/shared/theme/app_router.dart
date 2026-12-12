import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logging/app_logger.dart';
import '../../core/relay/relay_auth_error.dart';
import '../../features/auth/connect_device.dart';
import '../../features/auth/connect_failure.dart';
import '../../features/auth/screens/account_login_screen.dart';
import '../../features/auth/screens/device_picker_screen.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/connect_failure_view.dart';
import '../../features/chat/screens/usage_page.dart';
import '../../features/auth/screens/splash_screen.dart';
import '../../features/chat/screens/chat_screen.dart';
import '../../features/chat/screens/file_preview_screen.dart';
import '../../features/settings/screens/settings_screen.dart';
import '../../providers/app_providers.dart';
import '../../shared/theme/app_design_tokens.dart';
import '../../shared/entry_workspace.dart';
import '../../shared/widgets/in_app_browser_screen.dart';

/// 路由名称
class AppRoutes {
  AppRoutes._();

  static const String splash = '/splash';
  static const String login = '/login';
  static const String home = '/';
  static const String chat = '/chat';
  static const String settings = '/settings';
  static const String filePreview = '/file-preview';
  static const String usage = '/usage';

  /// 账号登录 (桌面端 3.16+/4.x)
  static const String accountLogin = '/account-login';

  /// 设备选择 (账号登录成功后)
  static const String devicePicker = '/device-picker';
  static const String browser = '/browser';
}

/// 根 Navigator (启动自动检查更新等全局弹窗用)
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// GoRouter 配置
final goRouterProvider = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: AppRoutes.splash,
  routes: [
    GoRoute(
      path: AppRoutes.splash,
      builder: (context, state) => const SplashScreen(),
    ),
    GoRoute(
      path: AppRoutes.login,
      builder: (context, state) => const LoginScreen(),
    ),
    GoRoute(
      path: AppRoutes.home,
      builder: (context, state) => const HomeRedirectScreen(),
    ),
    GoRoute(
      path: AppRoutes.settings,
      builder: (context, state) => const SettingsScreen(),
    ),
    GoRoute(
      path: AppRoutes.chat,
      builder: (context, state) {
        final workspaceKey = state.uri.queryParameters['workspace'] ?? '';
        final taskId = state.uri.queryParameters['task'];
        return ChatScreen(workspaceKey: workspaceKey, taskId: taskId);
      },
    ),
    GoRoute(
      path: AppRoutes.accountLogin,
      builder: (context, state) => const AccountLoginScreen(),
    ),
    GoRoute(
      path: AppRoutes.devicePicker,
      builder: (context, state) => const DevicePickerScreen(),
    ),
    GoRoute(
      path: AppRoutes.usage,
      builder: (context, state) => const UsagePage(),
    ),
    GoRoute(
      path: AppRoutes.filePreview,
      builder: (context, state) {
        final q = state.uri.queryParameters;
        return FilePreviewScreen(
          path: q['path'] ?? '',
          workspace: q['workspace'],
          line: int.tryParse(q['line'] ?? ''),
        );
      },
    ),
    GoRoute(
      path: AppRoutes.browser,
      builder: (context, state) => InAppBrowserScreen(
        // url 必填; 缺失/非法时浏览器页内显示错误态
        initialUrl: state.uri.queryParameters['url'] ?? '',
      ),
    ),
  ],
  errorBuilder: (context, state) => Scaffold(
    body: Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline, size: 64),
          const SizedBox(height: 16),
          Text('页面不存在: ${state.uri}'),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => context.go(AppRoutes.home),
            child: const Text('返回首页'),
          ),
        ],
      ),
    ),
  ),
);

/// '/' 兜底入口 — 无底部导航, 自动选定入口工作区后直达聊天页
/// (正常流程 Splash 已直达聊天, 这里只处理兜底/回退)。
class HomeRedirectScreen extends ConsumerStatefulWidget {
  const HomeRedirectScreen({super.key});

  @override
  ConsumerState<HomeRedirectScreen> createState() => _HomeRedirectScreenState();
}

class _HomeRedirectScreenState extends ConsumerState<HomeRedirectScreen> {
  String? _error;

  /// 握手失败的定性 (「重新登录 / 切换账号」据此决定先摆哪个账号体系)
  ConnectFailure? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
  }

  Future<void> _resolve() async {
    if (!mounted) return;
    setState(() {
      _error = null;
      _failure = null;
    });

    // 未登录 → 登录页
    final session = ref.read(sessionProvider).valueOrNull;
    if (session == null || !session.isValid) {
      context.go(AppRoutes.login);
      return;
    }

    try {
      var workspaces = ref.read(workspaceListProvider).valueOrNull;
      if (workspaces == null) {
        await ref.read(workspaceListProvider.notifier).load();
        if (!mounted) return;
        workspaces = ref.read(workspaceListProvider).valueOrNull;
      }
      // 握手被拒 / 桌面端未上线 / 登录过期: 显示真实原因并给出「选择设备」
      // 「重新登录」。以前只看有没有数据, 一律归为「暂无可用工作区」。
      final handshake = asHandshakeFailure(
        ref.read(workspaceListProvider).error,
      );
      if (handshake != null) {
        final failure = explainConnectFailure(
          handshake,
          evidence: ref.read(connectEvidenceProvider),
        );
        setState(() {
          _error = failure.message;
          _failure = failure;
        });
        return;
      }
      // 握手过了: 「换账号后的再试」到此为止, 之后同一台的失败另算
      final evidence = ref.read(connectEvidenceProvider);
      if (evidence?.afterProviderSwitch == true) {
        ref.read(connectEvidenceProvider.notifier).state =
            evidence!.withoutProviderSwitchFlag;
      }
      var entry = await pickEntryWorkspace(workspaces ?? const []);
      // 没有项目工作区: 桌面端可能只开着草稿对话 — 借它开桥, 读到全局项目树
      // (含历史项目) 后再定入口; 一个项目都没有就进那个草稿对话
      final host = ref.read(workspaceListProvider.notifier).bridgeHost;
      if (entry == null && host != null) {
        final repo = ref.read(workspaceRepositoryProvider);
        if (repo != null) {
          try {
            await repo.openWorkspace(host.workspaceIdentity);
          } catch (e) {
            appLog.w('[Home] 工作区 bridge 打开失败 (不阻塞): $e');
          }
          await ref.read(workspaceListProvider.notifier).loadTree();
          if (!mounted) return;
          entry = await pickEntryWorkspace(
            ref.read(workspaceListProvider).valueOrNull ?? const [],
          );
        }
        entry ??= host;
      }
      if (!mounted) return;
      if (entry != null) {
        ref.read(selectedWorkspaceProvider.notifier).state = entry;
        context.go(
          '${AppRoutes.chat}?workspace=${Uri.encodeComponent(entry.workspaceKey)}',
        );
      } else {
        setState(() => _error = '电脑端没有打开的工作区。请在电脑端 ZCode 打开一个项目或对话，然后重试');
      }
    } catch (e) {
      appLog.w('[Home] 工作区加载失败: $e');
      if (!mounted) return;
      setState(() => _error = '连接失败，请确认桌面端在线后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        // 出错时用统一的空状态组件 (跟随主题, 深浅色都对); 内容不足一屏时垂直居中
        child: _error == null
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      color: Colors.white.withValues(alpha: 0.5),
                      strokeWidth: 2,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '正在进入对话...',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.4),
                      fontSize: AppTextSizes.bodySm,
                    ),
                  ),
                ],
              )
            : Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: ConnectFailureView(
                  message: _error!,
                  failure: _failure ?? genericReloginFailure,
                  evidence: ref.watch(connectEvidenceProvider),
                  onRetry: _resolve,
                  onPickDevice: () => context.go(AppRoutes.devicePicker),
                  onRescan: () => context.go(AppRoutes.login),
                  // 扫码 / 粘贴来源的失败带着完整目标: 换账号后自动回到那一台
                  onSwitchAccount: () => switchAccountAndRetry(
                    context,
                    ref,
                    failure: _failure ?? genericReloginFailure,
                    evidence: ref.read(connectEvidenceProvider),
                  ),
                ),
              ),
      ),
    );
  }
}
