import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../providers/app_providers.dart';
import '../../../shared/theme/app_router.dart';
import '../widgets/usage_detail_sheet.dart';

/// 完整用量页 — 灵动岛 Live Activity 点击 (zcode://usage) 的深链落点。
/// 落地即弹用量详情底部表, 表关后返回原处。
class UsagePage extends ConsumerStatefulWidget {
  const UsagePage({super.key});

  @override
  ConsumerState<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends ConsumerState<UsagePage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await UsageDetailSheet.show(
        context,
        tokenUsage: null,
        quotaAsync: ref.read(glmQuotaProvider),
        onRefresh: () => ref.read(glmQuotaProvider.notifier).refresh(),
      );
      if (mounted) {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(AppRoutes.home);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(backgroundColor: Colors.transparent);
  }
}
