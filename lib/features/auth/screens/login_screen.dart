import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../shared/theme/app_design_tokens.dart';
import '../../../../shared/theme/app_router.dart';
import '../connect_device.dart';
import '../connect_failure.dart';

/// 登录页 — 「连接 ZCode」引导 (账号链路, 桌面端 4.x)
///
/// 三个入口, 都走账号凭据 (二维码里没有登录凭据, 远程服务只认账号):
/// - 「扫码关联桌面端」→ 扫桌面端「移动端远程控制」的二维码 (未登录先授权) →
///   直接连那一台, 不依赖设备列表;
/// - 「账号登录」→ 选账号体系并授权 → 设备选择页 → 连接;
/// - 「粘贴链接」→ 桌面端面板「复制链接」得到的地址, 与扫码等价。
class LoginScreen extends ConsumerWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.xxl),
              // 品牌块
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: Icon(
                  Icons.terminal,
                  size: 32,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                '连接 ZCode',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '扫电脑上的二维码，把手机和这台电脑关联起来',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),

              const SizedBox(height: AppSpacing.xl),

              // 主入口 — 扫桌面端二维码, 直接关联那一台 (不依赖设备列表)
              FilledButton.icon(
                onPressed: () => scanAndConnect(context, ref),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('扫码关联桌面端'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              // 不方便扫码: 登录同一账号后从设备列表里选
              // (不接力之前扫码留下的旧目标)
              OutlinedButton.icon(
                onPressed: () {
                  clearPendingScanTarget(ref);
                  context.go(AppRoutes.accountLogin);
                },
                icon: const Icon(Icons.login_rounded),
                label: const Text('账号登录'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              // 桌面端面板「复制链接」的地址与二维码等价
              TextButton.icon(
                onPressed: () => pasteAndConnect(context, ref),
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: const Text('无法扫码？粘贴桌面端复制的链接'),
              ),

              const SizedBox(height: AppSpacing.xl),
              const Divider(),
              const SizedBox(height: AppSpacing.md),

              // 帮助卡 (仪表盘卡片风格: 圆角 + 浅底)
              Container(
                padding: const EdgeInsets.all(AppSpacing.lg),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.help_outline,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Text('为什么要登录', style: theme.textTheme.titleSmall),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _step(
                      context,
                      '1',
                      '远程服务只认账号：手机和电脑登录同一个账号才能关联，'
                      '桌面端的「$kDesktopPanelName」面板上也是这样要求的',
                    ),
                    _step(
                      context,
                      '2',
                      '二维码里只有设备编号，不带登录凭据，所以关联前要登录一次；'
                      '登录后 App 会记住登录状态',
                    ),
                    _step(
                      context,
                      '3',
                      '电脑端用 BigModel 登录，这里就选 BigModel 并登录同一个账号；'
                      'Z.ai 同理',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 帮助步骤行: primary 色圆形序号 + 说明文字
  Widget _step(BuildContext context, String num, String text) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                num,
                style: TextStyle(
                  fontSize: AppTextSizes.caption,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}
