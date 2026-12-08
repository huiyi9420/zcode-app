import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/features/chat/screens/file_preview_screen.dart';

/// ```mermaid 源码切分纯函数单测
/// (特性: 文件预览 Markdown 渲染 + Mermaid 图 — 含多块/嵌套围栏/无闭合边界)
void main() {
  group('splitMarkdownSegments', () {
    test('普通文本无围栏 → 单个文本段, 内容逐字符保留', () {
      const src = '# 标题\n\n正文段落\n- 列表项\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isFalse);
      expect(segs.single.text, src);
    });

    test('空输入/纯空白文档 → 空列表 (纯空白段一律丢弃)', () {
      expect(splitMarkdownSegments(''), isEmpty);
      expect(splitMarkdownSegments('   \n  '), isEmpty);
    });

    test('图间连续多个空行 (join 为非空串但纯空白) 同样丢弃, 不产空白段', () {
      const src = '```mermaid\ngraph TD;\n```\n\n\n\n```mermaid\npie title X\n```\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 2);
      expect(segs[0].isMermaid, isTrue);
      expect(segs[0].text, 'graph TD;');
      expect(segs[1].isMermaid, isTrue);
      expect(segs[1].text, 'pie title X');
    });

    test('单个 mermaid 块: 前文 + 图 + 后文 → 三段, 图块剥离围栏', () {
      const src = '前文\n\n```mermaid\ngraph TD;\n  A-->B;\n```\n\n后文';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 3);
      expect(segs[0].isMermaid, isFalse);
      expect(segs[0].text, '前文\n');
      expect(segs[1].isMermaid, isTrue);
      expect(segs[1].text, 'graph TD;\n  A-->B;');
      expect(segs[2].isMermaid, isFalse);
      expect(segs[2].text, '\n后文');
    });

    test('多块 mermaid (``` 与 ~~~ 混用) 交错 → 按原文顺序切分', () {
      const src =
          '# 图一\n\n```mermaid\ngraph LR;\n```\n\n中间文字\n\n~~~mermaid\npie title X\n~~~\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 4);
      expect(segs[0].isMermaid, isFalse);
      expect(segs[0].text, '# 图一\n');
      expect(segs[1].isMermaid, isTrue);
      expect(segs[1].text, 'graph LR;');
      expect(segs[2].isMermaid, isFalse);
      expect(segs[2].text, '\n中间文字\n');
      expect(segs[3].isMermaid, isTrue);
      expect(segs[3].text, 'pie title X');
    });

    test('嵌套围栏: ```mermaid 在 ```text 块内 → 不误切, 整块保留为文本', () {
      const src = '```text\n示例:\n```mermaid\ngraph TD;\n```\n```\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isFalse);
      expect(segs.single.text, src);
    });

    test('异字符围栏互不相闭: ~~~ 块内的 ```mermaid 不误切', () {
      const src = '~~~\n```mermaid\ngraph TD;\n```\n~~~\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isFalse);
      expect(segs.single.text, src);
    });

    test('无闭合边界: ```mermaid 到 EOF 未闭合 → 弃候选, 整段原样文本', () {
      const src = '说明\n\n```mermaid\ngraph TD;\nA-->B;\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isFalse);
      expect(segs.single.text, src);
    });

    test('开行 4 个围栏需 ≥4 个闭合: 3 个 ``` 不算闭合', () {
      const src = '````mermaid\ngraph TD;\n```\n````\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isTrue);
      // 内部的 3 个 ``` 行是块内容, 原样保留
      expect(segs.single.text, 'graph TD;\n```');
    });

    test('info 大小写与前后空白不敏感; 块间纯空行段按约定丢弃', () {
      const src = '``` Mermaid\ngraph TD;\n```\n\n```mermaid \npie title X\n```\n';
      final segs = splitMarkdownSegments(src);
      // 两图之间的纯空行文本段 (join 后为空串) 被 flushText 丢弃
      expect(segs.length, 2);
      expect(segs[0].isMermaid, isTrue);
      expect(segs[0].text, 'graph TD;');
      expect(segs[1].isMermaid, isTrue);
      expect(segs[1].text, 'pie title X');
    });

    test('CRLF 换行 (Windows): mermaid 块正常闭合切分', () {
      const src = '前文\r\n\r\n```mermaid\r\ngraph TD;\r\n  A-->B;\r\n```\r\n\r\n后文\r\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 3);
      expect(segs[0].isMermaid, isFalse);
      expect(segs[0].text, '前文\n');
      expect(segs[1].isMermaid, isTrue);
      expect(segs[1].text, 'graph TD;\n  A-->B;');
      expect(segs[2].isMermaid, isFalse);
      expect(segs[2].text, '\n后文\n');
    });

    test('info 首词非 mermaid (如 mermaid-js) → 不切分', () {
      const src = '```mermaid-js\ngraph TD;\n```\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isFalse);
      expect(segs.single.text, src);
    });

    test('非 mermaid 代码块整体原样保留为文本段', () {
      const src = '看代码:\n\n```dart\nvoid main() {}\n```\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isFalse);
      expect(segs.single.text, src);
    });

    test('空 mermaid 块 (无内容) → 仍是 mermaid 段, 空源码交渲染组件回退', () {
      const src = '```mermaid\n```\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isTrue);
      expect(segs.single.text, isEmpty);
    });

    test('mermaid 块内容首尾空行原样保留', () {
      const src = '```mermaid\n\ngraph TD;\n  A-->B;\n\n```\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isTrue);
      expect(segs.single.text, '\ngraph TD;\n  A-->B;\n');
    });

    test('全文仅一个 mermaid 块 (无正文) → 单个 mermaid 段', () {
      const src = '```mermaid\ngraph TD;\nA-->B;\n```\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isTrue);
      expect(segs.single.text, 'graph TD;\nA-->B;');
    });

    test('前导缩进 ≤3 空格的开行有效; 4 空格缩进按 CommonMark 不算围栏', () {
      // 3 空格缩进开行 + 3 空格缩进闭行 → 正常切分
      const src3 = '   ```mermaid\ngraph TD;\n   ```\n';
      final a = splitMarkdownSegments(src3);
      expect(a.length, 1);
      expect(a.single.isMermaid, isTrue);
      expect(a.single.text, 'graph TD;');

      // 4 空格缩进是缩进代码块, 不开围栏 → 原样文本
      const src4 = '    ```mermaid\ngraph TD;\n    ```\n';
      final b = splitMarkdownSegments(src4);
      expect(b.length, 1);
      expect(b.single.isMermaid, isFalse);
      expect(b.single.text, src4);
    });

    test('info 首词后带附加 token (```mermaid title=x) → 仍按 mermaid 切分', () {
      const src = '```mermaid title=示例\ngraph TD;\n```\n';
      final segs = splitMarkdownSegments(src);
      expect(segs.length, 1);
      expect(segs.single.isMermaid, isTrue);
      expect(segs.single.text, 'graph TD;');
    });
  });
}
