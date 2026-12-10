import 'package:flutter/material.dart';

import '../../../core/network/zcode_account_identity.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../connect_failure.dart';

/// 连接失败的说明与出路 (路由兜底页用, 深色底、居中)。
///
/// 这里只管「什么定性给哪些按钮、按钮上写什么」; 点了做什么由调用方决定。
class ConnectFailureView extends StatelessWidget {
  final String message;
  final ConnectFailure failure;

  /// 这次连接的旁证: 扫码 / 粘贴来源的失败多给一个「重新扫码」
  final ConnectEvidence? evidence;

  final VoidCallback onRetry;
  final VoidCallback onPickDevice;
  final VoidCallback onRescan;
  final VoidCallback onSwitchAccount;

  const ConnectFailureView({
    super.key,
    required this.message,
    required this.failure,
    required this.onRetry,
    required this.onPickDevice,
    required this.onRescan,
    required this.onSwitchAccount,
    this.evidence,
  });

  @override
  Widget build(BuildContext context) {
    final switchTo = failure.switchProvider ? failure.suggestedProvider : null;
    // 换过账号仍被拒: 同一个二维码再试还是被拒, 主按钮换成「重新扫码」
    final staleTarget = failure.kind == ConnectFailureKind.staleTarget;
    const muted = TextStyle(color: Colors.white54);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.cloud_off_rounded, size: 48, color: Colors.white38),
        const SizedBox(height: 16),
        Text(
          keepIdUnbroken(message),
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: AppTextSizes.bodySm,
          ),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: staleTarget ? onRescan : onRetry,
          icon: Icon(
            staleTarget ? Icons.qr_code_scanner_rounded : Icons.refresh_rounded,
            size: 18,
          ),
          label: Text(staleTarget ? '重新扫码' : '重试'),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            TextButton.icon(
              onPressed: onPickDevice,
              icon: const Icon(Icons.devices_rounded, size: 18),
              label: const Text('选择设备', style: muted),
            ),
            // 扫码 / 粘贴来源: 二维码可能已刷新, 给一条回去重扫的路
            if (!staleTarget && evidence?.pairingTarget != null)
              TextButton.icon(
                onPressed: onRescan,
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: const Text('重新扫码', style: muted),
              ),
            TextButton.icon(
              onPressed: onSwitchAccount,
              icon: Icon(
                switchTo != null
                    ? Icons.swap_horiz_rounded
                    : Icons.login_rounded,
                size: 18,
                color: Colors.white54,
              ),
              label: Text(
                switchTo != null
                    ? '改用 ${providerLabelOf(switchTo.name)} 登录'
                    : '重新登录 / 切换账号',
                style: muted,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
