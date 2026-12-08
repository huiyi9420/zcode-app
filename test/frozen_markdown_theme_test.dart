// FrozenTailMarkdown 主题切换测试 — 回归: 切换深浅色后冻结/复用缓存
// 残留旧颜色 (真机 "主题切换渲染不正常" 的病灶)。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zcode_app/features/chat/widgets/frozen_markdown.dart';
import 'package:zcode_app/shared/widgets/ai_markdown.dart';

void main() {
  testWidgets('主题切换: ink 变化后冻结前缀与复用缓存重建为新色', (tester) async {
    // 数据足够长 (超过 maxTail) → 走冻结切分路径
    const data = '段落一。\n\n段落二。\n\n段落三。\n\n段落四。\n\n段落五。\n\n段落六。';

    Widget host(Color ink) => MaterialApp(
          home: Scaffold(
            body: FrozenTailMarkdown(
              data: data,
              isLive: true,
              ink: ink,
              codeBg: Colors.black26,
              maxTail: 10, // 强制推进冻结
            ),
          ),
        );

    await tester.pumpWidget(host(Colors.white));
    await tester.pumpAndSettle();
    // 冻结路径已建立: 至少存在一个 AiMarkdown
    expect(find.byType(AiMarkdown), findsWidgets);
    final whiteMd = tester.widgetList<AiMarkdown>(
      find.byType(AiMarkdown),
    );
    expect(whiteMd.every((m) => m.ink == Colors.white), isTrue);

    // 切换主题色 (同一数据) → 全部 AiMarkdown 重建为新色, 无残留
    await tester.pumpWidget(host(Colors.black));
    await tester.pumpAndSettle();
    final blackMd = tester.widgetList<AiMarkdown>(find.byType(AiMarkdown));
    expect(blackMd, isNotEmpty);
    expect(
      blackMd.every((m) => m.ink == Colors.black),
      isTrue,
      reason: '主题切换后所有 (含冻结前缀) AiMarkdown 必须重建为新色',
    );
  });
}
