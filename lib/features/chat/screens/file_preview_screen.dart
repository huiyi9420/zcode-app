import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/app_providers.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../../../shared/theme/app_router.dart';
import '../../../shared/widgets/ai_markdown.dart';
import '../../../shared/widgets/in_app_browser_screen.dart';
import '../../../shared/widgets/mermaid_view.dart';

// ================================================================
// 路径解析纯函数 (供单测 / message_bubble / plan_card 复用)
// ================================================================

/// 文件链接解析结果 (路径 + 可选 1-based 初始行号)
class FileLinkTarget {
  final String path;

  /// 尾缀 `:42` 解析出的初始行号 (1-based), 无则 null
  final int? line;

  const FileLinkTarget({required this.path, this.line});
}

/// 行号后缀 `:42` (纯数字才算行号, 避免误伤普通冒号路径)
final RegExp _lineSuffixRe = RegExp(r':(\d+)$');

/// 解析 markdown 链接 / 变更文件条目 → (绝对或相对)路径 + 可选行号。
///
/// - `file://` URI → 去掉 scheme 得本地路径
/// - `/` 开头绝对路径 → 原样; 尾缀 `:42` 解析为初始行号并剥离
///   (仅处理 `/` 开头路径, 避免误伤 Windows 盘符场景)
/// - 相对路径 → 与 [workspace] 拼接 (剥离开头 `./`); 无 workspace 时原样返回
FileLinkTarget parseFileLinkTarget(String raw, {String? workspace}) {
  var p = raw.trim();

  // file:// URI → 去掉 scheme 得本地路径
  if (p.startsWith('file://')) {
    p = p.substring('file://'.length);
  }

  // 尾缀 :42 → 行号 (仅 `/` 开头路径处理, 防 Windows 盘符误伤)
  int? line;
  if (p.startsWith('/')) {
    final m = _lineSuffixRe.firstMatch(p);
    if (m != null) {
      line = int.tryParse(m.group(1)!);
      p = p.substring(0, m.start);
    }
  }

  // 相对路径 → 与 workspace 拼接
  final ws = (workspace ?? '').trim();
  if (!p.startsWith('/') && ws.isNotEmpty) {
    var rel = p;
    while (rel.startsWith('./')) {
      rel = rel.substring(2);
    }
    p = ws.endsWith('/') ? '$ws$rel' : '$ws/$rel';
  }

  return FileLinkTarget(path: p, line: line);
}

/// 构造文件预览页路由 URL (query 已 encode; [path] 传解析后的目标路径)
String filePreviewRouteUrl(String path, {String? workspace, int? line}) {
  final q = <String>[
    'path=${Uri.encodeComponent(path)}',
    if (workspace != null && workspace.isNotEmpty)
      'workspace=${Uri.encodeComponent(workspace)}',
    if (line != null) 'line=$line',
  ].join('&');
  return '${AppRoutes.filePreview}?$q';
}

// ================================================================
// Markdown 分段纯函数 (供单测 / 文件预览 md 渲染复用)
// ================================================================

/// 围栏开行: ≤3 前导空格 + 3 个以上连续 ``` 或 ~~~ + 可选 info 串
final RegExp _fenceOpenRe = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})[ \t]*([^`~]*)?$');

/// 围栏闭行: ≤3 前导空格 + 同字符连续围栏 (≥ 开行长度) + 其后仅空白
final RegExp _fenceCloseRe = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})[ \t]*$');

/// Markdown 分段结果: 普通文本段 或 mermaid 源码段
class MdSegment {
  final String text;

  /// true = ```mermaid 围栏块内容 (不含围栏); false = 普通 markdown 文本
  final bool isMermaid;

  const MdSegment({required this.text, this.isMermaid = false});
}

/// 把 markdown 全文切成 [MdSegment] 列表: 顶层 ```mermaid 围栏块单独成段,
/// 其余内容 (其他语言代码块、嵌套在代码块内的 ```mermaid 行、未闭合围栏)
/// 原样保留为文本段, 交给 AiMarkdown 渲染。
///
/// 约定:
/// - 输入 CRLF/CR 先归一为 LF (闭围栏正则要求行尾无 `\r`, 否则 Windows
///   换行文件的 mermaid 块永不闭合; 文本段行尾 `\r` 一并清理, markdown
///   渲染无视觉差异)。
/// - 仅由空白行组成的文本段 (join 后 trim 为空串) 一律丢弃 — 单个/连续
///   多个空行都无视觉意义, 也避免为图块间空行生成空白段 (段内空行仍
///   保留, 如 '前文\n')。
///
/// 围栏规则 (CommonMark 简化版):
/// - 开行: ≤3 前导空格 + 3+ 连续 ``` 或 ~~~, 后接 info 串; info 首词为
///   `mermaid` (大小写不敏感) 且当前不在任何围栏内 → 图块候选。
/// - 闭合: 同字符、长度 ≥ 开行、其后仅空白 → 闭合; 到 EOF 未闭合 → 弃候选,
///   整块 (含围栏) 按普通文本原样保留。
/// - 任何围栏块内部一律不透传扫描 — 嵌套的 ```mermaid 行只是块内容,
///   不会被误切出来 (非 mermaid 块整体跳过)。
List<MdSegment> splitMarkdownSegments(String text) {
  final segs = <MdSegment>[];
  final textParts = <String>[];
  // CRLF/CR → LF 归一 (见 doc: Windows 换行文件 mermaid 块须正常闭合)
  final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

  void flushText() {
    if (textParts.isEmpty) return;
    final joined = textParts.join('\n');
    // trim 判定: 连续多个空行 join 为 '\n' 等非空串但同样纯空白,
    // 一并丢弃 (见函数 doc 约定)
    if (joined.trim().isNotEmpty) segs.add(MdSegment(text: joined));
    textParts.clear();
  }

  var i = 0;
  while (i < lines.length) {
    final open = _fenceOpenRe.firstMatch(lines[i]);
    if (open != null) {
      final fence = open.group(1)!;
      final info = (open.group(2) ?? '').trim().split(RegExp(r'[ \t]+')).first;
      final isMermaid = info.toLowerCase() == 'mermaid';

      // 向后找闭合行 (同字符, 长度 ≥ 开行, 其后仅空白)
      var j = i + 1;
      var closed = false;
      while (j < lines.length) {
        final c = _fenceCloseRe.firstMatch(lines[j]);
        if (c != null &&
            c.group(1)![0] == fence[0] &&
            c.group(1)!.length >= fence.length) {
          closed = true;
          break;
        }
        j++;
      }

      if (isMermaid && closed) {
        flushText();
        final body = lines.sublist(i + 1, j).join('\n');
        segs.add(MdSegment(text: body, isMermaid: true));
        i = j + 1;
        continue;
      }
      // 非 mermaid 块 (或未闭合的候选): 整块含围栏原样保留为文本
      if (closed) {
        textParts.addAll(lines.sublist(i, j + 1));
        i = j + 1;
        continue;
      }
      textParts.addAll(lines.sublist(i));
      i = lines.length;
      continue;
    }
    textParts.add(lines[i]);
    i++;
  }
  flushText();
  return segs;
}

// ================================================================
// 文件预览页
// ================================================================

/// 文件预览页 — 通过 relay 会话 RPC (file/readTextFile) 读远端文件内容。
///
/// go_router query 参数: `path`(原始路径, 可绝对可相对)、
/// `workspace`(可选, workspacePath)、`line`(可选, 1-based 初始行)。
class FilePreviewScreen extends ConsumerStatefulWidget {
  /// 原始路径 (可绝对可相对, 可带 `:42` 行号尾缀)
  final String path;

  /// workspacePath — 相对路径拼接用
  final String? workspace;

  /// 1-based 初始行号
  final int? line;

  const FilePreviewScreen({
    super.key,
    required this.path,
    this.workspace,
    this.line,
  });

  @override
  ConsumerState<FilePreviewScreen> createState() => _FilePreviewScreenState();
}

class _FilePreviewScreenState extends ConsumerState<FilePreviewScreen> {
  /// 超过 256K 字符只显示前 256K 字符 (按 String.length 字符数截断,
  /// 与字节数不完全等价 — 中文 1 字符 3 字节, 实际截断量更大)
  static const int _maxChars = 256 * 1024;

  /// 行号跳转估算: 20px/行 (mono 13px × height 1.5 ≈ 19.5, 取整)
  static const double _lineHeightPx = 20;

  late Future<String> _future = _load();
  final ScrollController _scroll = ScrollController();

  /// 解析后的目标路径
  FileLinkTarget get _target =>
      parseFileLinkTarget(widget.path, workspace: widget.workspace);

  /// .md / .markdown → markdown 分段渲染 (mermaid 图 + AiMarkdown)
  bool get _isMarkdown {
    final lower = _target.path.toLowerCase();
    return lower.endsWith('.md') || lower.endsWith('.markdown');
  }

  /// 经 relay RPC 读远端文件全文 (契约: channel 'file' / readTextFile)
  Future<String> _load() async {
    final client = ref.read(relayClientProvider);
    if (client == null) {
      throw Exception('未连接桌面端, 无法读取文件');
    }
    final resp = await client.rpcCall('file', 'readTextFile', [
      {'path': _target.path},
    ]);
    if (!resp.isOk) {
      throw Exception(resp.errorMessage ?? '未知错误');
    }
    final body = resp.body;
    if (body is Map && body['content'] is String) {
      return body['content'] as String;
    }
    throw Exception('响应格式异常');
  }

  void _retry() {
    setState(() => _future = _load());
  }

  /// 按初始行号跳转 (20px/行 估算, 简单实现)
  void _jumpToLine() {
    final line = widget.line;
    if (line == null || line <= 1 || !_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final offset = (line - 1) * _lineHeightPx;
    _scroll.jumpTo(offset > max ? max : offset);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _target.path.isEmpty ? '(未指定路径)' : _target.path.split('/').last;

    return Scaffold(
      appBar: AppBar(
        // 长按标题查看完整路径
        title: GestureDetector(
          onLongPress: () => _showFullPath(context),
          child: Text(name),
        ),
      ),
      body: FutureBuilder<String>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return _errorView(theme, '${snap.error}');
          }
          final content = snap.data ?? '';
          if (content.isEmpty) {
            return Center(
              child: Text(
                '(空文件)',
                style: TextStyle(
                  fontSize: AppTextSizes.bodySm,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            );
          }
          return _contentView(theme, content);
        },
      ),
    );
  }

  /// 正文: md/markdown 走分段渲染, 其余保持行号 + 等宽文本视图
  Widget _contentView(ThemeData theme, String content) {
    if (_isMarkdown) return _markdownView(theme, content);
    var text = content;
    var truncated = false;
    if (text.length > _maxChars) {
      text = text.substring(0, _maxChars);
      truncated = true;
    }
    final buf = StringBuffer();
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      buf.writeln('${(i + 1).toString().padLeft(4)}  ${lines[i]}');
    }
    // 内容落地后跳初始行 (每帧调度幂等, 无副作用)
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToLine());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (truncated) _truncatedBanner(),
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: SelectableText(
              buf.toString(),
              style: AppText.mono(context, size: AppTextSizes.mono),
            ),
          ),
        ),
      ],
    );
  }

  /// md 渲染: 切出 ```mermaid 图块用 MermaidView, 其余段落用 AiMarkdown。
  /// 行号跳转对 md 视图禁用 (渲染后行高不等, 行号估算无意义)。
  Widget _markdownView(ThemeData theme, String content) {
    var text = content;
    var truncated = false;
    if (text.length > _maxChars) {
      text = text.substring(0, _maxChars);
      truncated = true;
    }
    final segments = splitMarkdownSegments(text);
    final ink = theme.colorScheme.onSurface;
    final codeBg = theme.brightness == Brightness.dark
        ? theme.colorScheme.surfaceContainerLowest
        : theme.colorScheme.surfaceContainerHighest;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (truncated) _truncatedBanner(),
        Expanded(
          // 惰性构建: 图多文档只实例化视口附近的 WebView, 避免一次性起
          // N 个 WebView 的内存/CPU 峰值; 滚出视口的图销毁, 滚回时重建
          // (JS 资产已静态缓存, 仅重解析渲染一次)
          child: ListView.builder(
            padding: const EdgeInsets.all(AppSpacing.md),
            itemCount: segments.length,
            itemBuilder: (context, index) {
              final seg = segments[index];
              return seg.isMermaid
                  ? MermaidView(source: seg.text)
                  : AiMarkdown(
                      data: seg.text,
                      ink: ink,
                      codeBg: codeBg,
                      isStreaming: false,
                      onLinkTap: _onMarkdownLink,
                    );
            },
          ),
        ),
      ],
    );
  }

  /// md 内链接点击: 共享分流 — http(s) → 站内浏览器 (push 保栈, 与
  /// message_bubble/mcp_tab/settings 三入口一致, 浏览器 AppBar 可返回
  /// 文件预览); 其他 scheme → 系统外开; 无 scheme 的相对路径本页暂不
  /// 接管, 给轻提示反馈 (避免点击无响应)
  Future<void> _onMarkdownLink(String url, String title) async {
    final result = await openLinkInApp(context, url);
    if (result == LinkOpenResult.notLink && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('暂不支持该链接类型')),
      );
    }
  }

  /// 截断警告横幅 (文本/md 两条路径共用)
  Widget _truncatedBanner() {
    return Container(
      width: double.infinity,
      color: AppColors.warningContainer,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: const Text(
        '文件过大, 仅显示前 256K 字符',
        style: TextStyle(
          fontSize: AppTextSizes.caption,
          color: AppColors.warning,
        ),
      ),
    );
  }

  Widget _errorView(ThemeData theme, String message) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40, color: AppColors.danger),
            const SizedBox(height: AppSpacing.md),
            Text(
              '无法读取文件',
              style: TextStyle(
                fontSize: AppTextSizes.titleSm,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTextSizes.bodySm,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _target.path,
              textAlign: TextAlign.center,
              style: AppText.mono(
                context,
                size: AppTextSizes.monoXs,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: _retry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  /// 长按标题 → 完整路径弹窗
  void _showFullPath(BuildContext context) {
    final path = _target.path;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('完整路径'),
        content: SelectableText(
          path.isEmpty ? '(未指定)' : path,
          style: AppText.mono(ctx, size: AppTextSizes.monoSm),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}
