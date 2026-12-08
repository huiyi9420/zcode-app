// iOS 实底头部 (信息行 + 按钮行) widget 测试。
// 关键: 使用与生产完全一致的接线 — 真实 Scaffold.appBar + extendBodyBehindAppBar,
// 底部衬深色消息气泡; 验证头部不透明 (内容被遮住)、信息行内嵌、标题有背景胶囊。
// (dart:io 在测试宿主恒 false, 故 ChatFloatingHeader 用 Theme.platform 判定 iOS)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zcode_app/features/chat/widgets/chat_floating_header.dart';
import 'package:zcode_app/features/chat/widgets/composer.dart';

/// 生产等价脚手架: 深色 iOS 主题 + 灵动岛安全区 (59) + 下方深色消息流
Widget _productionLikeWrap(
  PreferredSizeWidget appBar, {
  bool withMessages = true,
}) {
  final theme = ThemeData.dark(useMaterial3: true).copyWith(
    scaffoldBackgroundColor: const Color(0xFF08090A),
    platform: TargetPlatform.iOS,
  );
  return MaterialApp(
    theme: theme,
    home: Scaffold(
      backgroundColor: const Color(0xFF08090A),
      extendBodyBehindAppBar: true,
      appBar: appBar,
      body: withMessages
          ? ListView(
              children: [
                const SizedBox(height: 160),
                for (var i = 0; i < 4; i++)
                  Align(
                    alignment: i.isEven
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: Container(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      constraints: const BoxConstraints(maxWidth: 260),
                      decoration: BoxDecoration(
                        color: i.isEven
                            ? const Color(0xFF1C1F26) // 深色 AI 气泡
                            : const Color(0xFF2B4C8C), // 蓝色用户气泡
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Text(
                        '滚动内容样本 — 应被实底头部遮住',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ),
                  ),
              ],
            )
          : const SizedBox.expand(),
    ),
  );
}

ChatFloatingHeader _header({bool withGauge = true}) => ChatFloatingHeader(
      title: 'zcode-app 协议适配',
      contextIndicator: withGauge
          ? const ContextLengthIndicator(
              usage: (input: 43210, output: 1200, max: 200000),
            )
          : null,
      usagePill: withGauge ? const Text('42%') : null,
      islandGauge: withGauge
          ? const IslandGaugeData(
              ctxRatio: 43210 / 200000,
              ctxText: '43.2k',
              quotaRatio: 0.10,
              quotaText: '10%',
            )
          : null,
      onMenuTap: () {},
      onNewChat: () {},
      onOpenSettings: () {},
    );

void _islandViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 3.0;
  tester.view.physicalSize = const Size(1179, 2556); // iPhone 15: 393x852 逻辑
  tester.view.padding = FakeViewPadding(top: 59 * 3); // 灵动岛安全区 59
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('生产接线: 能量带贴硬件岛两侧 (状态栏带内), 带实际数值, 伪岛已移除',
      (tester) async {
    _islandViewport(tester);
    await tester.pumpWidget(_productionLikeWrap(_header()));
    await tester.pumpAndSettle();

    final band = find.byKey(const ValueKey('chatHeaderIslandBand'));
    expect(band, findsOneWidget);
    // 实际数值显示: 菜单行 chip「43.2k · 10%」(状态栏保持干净 — QQ音乐范式)
    expect(find.byKey(const ValueKey('chatHeaderUsageChip')), findsOneWidget);
    expect(find.textContaining('43.2k'), findsOneWidget);
    expect(find.textContaining('10%'), findsOneWidget);
    // 伪岛悬浮胶囊已移除
    expect(find.byKey(const ValueKey('chatHeaderIslandPill')), findsNothing);
    // 按钮行在能量带之下
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('chatHeaderPillRight'))).dy,
      greaterThanOrEqualTo(59),
    );

    // ── 岛几何断言 (苹果 14Pro~15Pro 实测: 岛 ≈126×37pt, 上沿 11pt) ──
    // 状态栏带内不再有文本 (QQ音乐范式: 数值移到菜单行 chip)
    expect(find.text('43.2k'), findsNothing);
    // 环轨道 CustomPaint 存在 (包抱环本体): 轨道贴岛几何
    // (画布 left = (393-126)/2-4-3 = 124.5, 宽 = 126+8+6 = 140)
    final ring = find.byWidgetPredicate(
      (w) =>
          w is CustomPaint &&
          w.painter.runtimeType.toString() == '_IslandRingPainter',
    );
    expect(ring, findsOneWidget);
    final ringBox = tester.getTopLeft(ring.first);
    // ringGap=-1.5: 画布原点 = 岛左上角 - 1.5 (可见间隙 3pt 吸附)
    expect(ringBox.dx, closeTo((393.0 - 126.0) / 2 - 1.5, 1));
    expect(ringBox.dy, closeTo(9.5, 1));
  });

  testWidgets('生产接线: 标题无独立背景 (与整体设计语言一致)', (tester) async {
    _islandViewport(tester);
    await tester.pumpWidget(_productionLikeWrap(_header()));
    await tester.pumpAndSettle();
    expect(find.text('zcode-app 协议适配'), findsOneWidget);
    // 标题文本祖先链上没有带 BoxDecoration 的容器 (无独立背景)
    final decorated = find.ancestor(
      of: find.text('zcode-app 协议适配'),
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration,
      ),
    );
    expect(decorated, findsNothing);
  });

  testWidgets('生产接线: 无用量数据 → 上下文显示 -- 占位 (进入会话即时可见)',
      (tester) async {
    _islandViewport(tester);
    await tester.pumpWidget(
      _productionLikeWrap(
        ChatFloatingHeader(
          title: 't',
          islandGauge: const IslandGaugeData(
            ctxRatio: 0,
            ctxText: '--',
            quotaRatio: 0,
            quotaText: '0%',
          ),
          onMenuTap: () {},
          onNewChat: () {},
          onOpenSettings: () {},
        ),
        withMessages: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('--'), findsOneWidget);
    expect(find.textContaining('0%'), findsOneWidget);
    expect(find.byKey(const ValueKey('chatHeaderIslandBand')), findsOneWidget);
  });

  testWidgets('golden 深色: 实底头部真实对比度 (深色消息气泡衬底)', (tester) async {
    _islandViewport(tester);
    tester.view.physicalSize = const Size(1179, 1400); // 只取顶部区域
    await tester.pumpWidget(_productionLikeWrap(_header()));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('chat_header_island_golden.png'),
    );
  });

  testWidgets('golden 浅色: 头部与能量条在浅色主题下可读', (tester) async {
    _islandViewport(tester);
    tester.view.physicalSize = const Size(1179, 1400);
    final light = ThemeData.light(useMaterial3: true).copyWith(
      scaffoldBackgroundColor: Colors.white,
      platform: TargetPlatform.iOS,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: light,
        home: Scaffold(
          backgroundColor: Colors.white,
          extendBodyBehindAppBar: true,
          appBar: _header(),
          body: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('chat_header_island_light_golden.png'),
    );
  });
}
