// Todo 计划面板「推进过程可视化」widget 测试 (特性 F)。
// 桩数据驱动, 不依赖真实 relay: 三态可视区分 / 当前步骤高亮 /
// 运行中自动展开 / 运行中手动收起不抢回 / 完成后可收起 /
// 展开态自动滚动跟随。
// 另附特性 A 的 iPad 头部岛带隐藏门控 (窗口尺寸启发式: 最短边 >= 600
// 或分屏下长边 >= 1000) 与 iPad 状态栏占位 (菜单行须在状态栏之下)。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zcode_app/features/chat/widgets/chat_floating_header.dart';
import 'package:zcode_app/features/chat/widgets/plan_list.dart';
import 'package:zcode_app/providers/chat_provider.dart';
import 'package:zcode_app/shared/theme/app_design_tokens.dart';

PlanItem _item(String text, TodoStatus status) =>
    PlanItem(content: text, status: status);

/// 面板测试脚手架: 直接挂 PlanList (展开/收起不依赖 ChatScreen 的 Positioned)
Widget _wrapPlan(List<PlanItem> plan, {bool isResponding = false}) =>
    MaterialApp(
      home: Scaffold(
        body: PlanList(
          plan: plan,
          theme: ThemeData(useMaterial3: true),
          isResponding: isResponding,
        ),
      ),
    );

void main() {
  testWidgets('折叠态 → 三态图标可视区分 + 步骤序号 + 当前步骤高亮', (tester) async {
    // 初始全 pending 且未运行 → 折叠 (只显示摘要头, 无行)
    await tester.pumpWidget(
      _wrapPlan([
        _item('准备环境', TodoStatus.pending),
        _item('写代码', TodoStatus.pending),
        _item('跑测试', TodoStatus.pending),
      ]),
    );
    expect(find.byType(PlanRow), findsNothing);
    expect(find.text('0/3'), findsOneWidget);

    // 更新为三态数据 → 出现进行中步骤 → 自动展开
    await tester.pumpWidget(
      _wrapPlan([
        _item('准备环境', TodoStatus.pending),
        _item('写代码', TodoStatus.inProgress),
        _item('跑测试', TodoStatus.completed),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlanRow), findsNWidgets(3));
    // 展开态头部改显 "第 N/M 步" (任务名不再与行内标题重复)
    expect(find.text('第 2/3 步'), findsOneWidget);

    // 三态图标区分
    expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget); // 待办
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget); // 进行中
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget); // 完成
    // 步骤序号 (1/2/3)
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    // 当前步骤高亮容器 (强调色容器底 + 左竖条)
    final activeRow = tester.widget<Container>(
      find.byKey(const ValueKey('planRowActive')),
    );
    expect(
      (activeRow.decoration! as BoxDecoration).color,
      AppColors.accentContainer,
    );
  });

  testWidgets('任务运行中自动展开 (isResponding 由静转动)', (tester) async {
    final plan = [
      _item('A', TodoStatus.pending),
      _item('B', TodoStatus.pending),
    ];
    await tester.pumpWidget(_wrapPlan(plan)); // 静止 → 折叠
    expect(find.byType(PlanRow), findsNothing);

    // 同位置重建 (State 保留) → AI 开始回话 → 自动展开
    await tester.pumpWidget(_wrapPlan(plan, isResponding: true));
    await tester.pumpAndSettle();
    expect(find.byType(PlanRow), findsNWidgets(2));
  });

  testWidgets('出现进行中步骤自动展开 (无需 isResponding)', (tester) async {
    final pending = [
      _item('A', TodoStatus.pending),
      _item('B', TodoStatus.pending),
    ];
    await tester.pumpWidget(_wrapPlan(pending));
    expect(find.byType(PlanRow), findsNothing);

    // 首个步骤转为进行中 → 自动展开
    await tester.pumpWidget(
      _wrapPlan([
        _item('A', TodoStatus.inProgress),
        _item('B', TodoStatus.pending),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlanRow), findsNWidgets(2));
  });

  testWidgets('运行中用户手动收起 → 步骤推进不被自动抢回', (tester) async {
    await tester.pumpWidget(
      _wrapPlan([
        _item('A', TodoStatus.inProgress),
        _item('B', TodoStatus.pending),
      ], isResponding: true),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlanRow), findsNWidgets(2)); // 挂载即运行 → 自动展开

    // 用户手动收起
    await tester.tap(find.text('0/2'));
    await tester.pumpAndSettle();
    expect(find.byType(PlanRow), findsNothing);

    // 步骤推进 (A 完成 → B 进行中) 且仍在回话 → 保持折叠 (不抢回)
    await tester.pumpWidget(
      _wrapPlan([
        _item('A', TodoStatus.completed),
        _item('B', TodoStatus.inProgress),
      ], isResponding: true),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlanRow), findsNothing);
  });

  testWidgets('全部完成 → 摘要显示完成态, 不自动展开且可手动收起', (tester) async {
    final done = [
      _item('A', TodoStatus.completed),
      _item('B', TodoStatus.completed),
    ];
    await tester.pumpWidget(_wrapPlan(done));
    // 完成态摘要: 2/2 + 已全部完成; 未运行不自动展开
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('已全部完成'), findsOneWidget);
    expect(find.byType(PlanRow), findsNothing);

    await tester.tap(find.text('2/2'));
    await tester.pumpAndSettle();
    expect(find.byType(PlanRow), findsNWidgets(2));

    await tester.tap(find.text('2/2'));
    await tester.pumpAndSettle();
    expect(find.byType(PlanRow), findsNothing); // 完成后可收起
  });

  testWidgets('展开态当前步骤推进 → 列表自动滚动跟随', (tester) async {
    // 16 步, 进行中在第 14 步: 超出面板可视高度 (~240), 需滚动才能看到
    final plan = List.generate(
      16,
      (i) => _item(
        '任务 ${i + 1}',
        i == 13 ? TodoStatus.inProgress : TodoStatus.pending,
      ),
    );
    // 运行中挂载 → initState 自动展开 + 自动滚动到当前步骤
    await tester.pumpWidget(_wrapPlan(plan, isResponding: true));
    await tester.pumpAndSettle();

    final panelRect = tester.getRect(find.byType(PlanList));
    // 当前步骤 (第 14 步) 行在面板可视区内 (descendant 限定行内文本;
    // 离屏行会被 shrinkWrap 列表回收, 不能作为 finder 目标)
    final currentRowText = find.descendant(
      of: find.byKey(const ValueKey('planRowActive')),
      matching: find.text('任务 14'),
    );
    expect(currentRowText, findsOneWidget);
    final currentRect = tester.getRect(currentRowText);
    expect(currentRect.top, greaterThanOrEqualTo(panelRect.top));
    expect(currentRect.bottom, lessThanOrEqualTo(panelRect.bottom));
    // 跟随滚动确实发生: 列表滚动偏移 > 0
    // (不滚动时第 14 步仍在 ~240 高视口之外, 上一条断言已排除该情况)
    final scrollableState = tester.state<ScrollableState>(
      find.ancestor(
        of: find.byKey(const ValueKey('planRowActive')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollableState.position.pixels, greaterThan(0));
  });

  testWidgets('已展开时任务启动 (无展开动画) → 滚动跟随不失效 (回归)', (tester) async {
    // 回归: 静止时用户手动展开 → AI 开始回话。此时 AnimatedSize 尺寸
    // 无变化不播动画, onEnd 不触发 — 若此时误置 _expanding, 会永久卡
    // true 导致后续步骤推进全都不再滚动跟随。
    final plan = List.generate(
      16,
      (i) => _item('任务 ${i + 1}', TodoStatus.pending),
    );
    // 静止挂载 (全 pending) → 折叠; 手动展开
    await tester.pumpWidget(_wrapPlan(plan));
    await tester.tap(find.text('0/16'));
    await tester.pumpAndSettle();
    // 列表懒加载: 只断言行已渲染 (viewport 内可见部分), 不数满 16
    expect(find.byType(PlanRow), findsWidgets);

    // 任务启动: 第 14 步进行中 (超出 ~240 高视口, 需滚动跟随)
    await tester.pumpWidget(
      _wrapPlan(
        List.generate(
          16,
          (i) => _item(
            '任务 ${i + 1}',
            i == 13 ? TodoStatus.inProgress : TodoStatus.pending,
          ),
        ),
        isResponding: true,
      ),
    );
    await tester.pumpAndSettle();

    // 滚动跟随生效: 当前步骤行在面板可视区内, 列表滚动偏移 > 0
    final panelRect = tester.getRect(find.byType(PlanList));
    final currentRowText = find.descendant(
      of: find.byKey(const ValueKey('planRowActive')),
      matching: find.text('任务 14'),
    );
    expect(currentRowText, findsOneWidget);
    final currentRect = tester.getRect(currentRowText);
    expect(currentRect.top, greaterThanOrEqualTo(panelRect.top));
    expect(currentRect.bottom, lessThanOrEqualTo(panelRect.bottom));
    final scrollableState = tester.state<ScrollableState>(
      find.ancestor(
        of: find.byKey(const ValueKey('planRowActive')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollableState.position.pixels, greaterThan(0));
  });

  testWidgets('全部完成但仍回话中 → 展开态显示 "第 M/M 步" (不出 "第 0 步")', (tester) async {
    // 运行中挂载 (1 完成 1 进行) → 自动展开; 步骤全绿但 AI 还在收尾回话
    await tester.pumpWidget(
      _wrapPlan([
        _item('A', TodoStatus.completed),
        _item('B', TodoStatus.inProgress),
      ], isResponding: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 2/2 步'), findsOneWidget);

    // B 也完成, 仍在回话 → 过渡态钳到末步 (isAllDone 需回话结束)
    await tester.pumpWidget(
      _wrapPlan([
        _item('A', TodoStatus.completed),
        _item('B', TodoStatus.completed),
      ], isResponding: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 2/2 步'), findsOneWidget);
    expect(find.textContaining('第 0'), findsNothing);

    // 回话结束 → 完成态文案
    await tester.pumpWidget(
      _wrapPlan([
        _item('A', TodoStatus.completed),
        _item('B', TodoStatus.completed),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('已全部完成'), findsOneWidget);
  });

  // ── 特性 A: iPad 头部岛带门控 ──

  ChatFloatingHeader makeHeader() => ChatFloatingHeader(
        title: 't',
        islandGauge: const IslandGaugeData(
          ctxRatio: 0.2,
          ctxText: '10k',
          quotaRatio: 0.1,
          quotaText: '10%',
        ),
        onMenuTap: () {},
        onNewChat: () {},
        onOpenSettings: () {},
      );

  Widget wrapHeader(ChatFloatingHeader header) {
    final theme = ThemeData(useMaterial3: true).copyWith(
      platform: TargetPlatform.iOS,
    );
    return MaterialApp(
      theme: theme,
      home: Scaffold(appBar: header, body: const SizedBox.expand()),
    );
  }

  testWidgets('iPad (窗口最短边>=600): 隐藏岛带只留菜单行, 菜单行在状态栏之下', (tester) async {
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(2048, 2732); // 1024x1366 逻辑 (iPad)
    tester.view.padding = const FakeViewPadding(top: 48); // iPad 状态栏 24pt@dpr2
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrapHeader(makeHeader()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('chatHeaderIslandBand')), findsNothing);
    expect(find.byKey(const ValueKey('chatHeaderPillLeft')), findsOneWidget);
    expect(find.byKey(const ValueKey('chatHeaderUsageChip')), findsOneWidget);
    expect(find.textContaining('10k'), findsOneWidget);
    // 岛带隐藏后菜单行不能顶到 y=0 与状态栏 (时间/电池) 重叠 —
    // 占位 SizedBox(height: padTop) 保证按钮行在安全区下沿之下
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('chatHeaderPillLeft'))).dy,
      greaterThanOrEqualTo(24),
    );
  });

  testWidgets('iPad 分屏窄窗 (最短边<600 但长边>=1000): 同样隐藏岛带', (tester) async {
    tester.view.devicePixelRatio = 2.0;
    // 1/3 Split View: 436x1024 逻辑 — 最短边 < 600, 长边 >= 1000
    tester.view.physicalSize = const Size(872, 2048);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrapHeader(makeHeader()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('chatHeaderIslandBand')), findsNothing);
    expect(find.byKey(const ValueKey('chatHeaderUsageChip')), findsOneWidget);
  });

  testWidgets('手机 (窗口最短边<600): 岛带正常渲染', (tester) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(1179, 2556); // iPhone 15: 393x852 逻辑
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrapHeader(makeHeader()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('chatHeaderIslandBand')), findsOneWidget);
  });
}
