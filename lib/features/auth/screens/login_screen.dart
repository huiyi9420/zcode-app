import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../shared/theme/app_design_tokens.dart';
import '../../../../shared/theme/app_router.dart';
import '../connect_device.dart';

/// 登录页 — 「连接 ZCode」引导 (账号链路, 桌面端 4.x)
///
/// 两个入口, 都走账号凭据 (ws2 不再接受 hash 扫码):
/// - 「账号登录」→ 选账号体系并授权 → 设备选择页 → 连接;
/// - 「扫码连接」→ 扫桌面端「远程控制」的二维码 (未登录先授权) → 直接连那台。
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
                '登录与桌面端相同的账号, 远程控制你的电脑',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),

              const SizedBox(height: AppSpacing.xl),

              // 主 CTA — 账号登录后从设备列表里选
              FilledButton.icon(
                onPressed: () => context.go(AppRoutes.accountLogin),
                icon: const Icon(Icons.login_rounded),
                label: const Text('账号登录'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              // 次入口 — 扫桌面端二维码, 直接连那一台
              OutlinedButton.icon(
                onPressed: () => scanAndConnect(context, ref),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('扫码连接'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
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
                        Text('如何连接', style: theme.textTheme.titleSmall),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _step(
                      context,
                      '1',
                      '在桌面端登录 Z.ai 或 BigModel 账号, 打开「远程控制」',
                    ),
                    _step(
                      context,
                      '2',
                      '点「账号登录」用同一个账号授权, 或点「扫码连接」直接扫桌面端的二维码',
                    ),
                    _step(
                      context,
                      '3',
                      '桌面端与这里必须是同一个账号, 否则看不到设备',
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
