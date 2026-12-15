import 'dart:io';

import 'package:flutter/material.dart';

import '../../../shared/widgets/chat_tool_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/app_providers.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../../../shared/theme/app_router.dart';
import '../../../shared/widgets/ai_markdown.dart';
import '../../../shared/widgets/in_app_browser_screen.dart';
import '../../../shared/widgets/mermaid_view.dart';
import '../../../shared/widgets/code_highlight.dart';
import '../../files/services/ios_file_preview.dart';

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

/// Windows 绝对路径: 盘符 `C:\...` / `C:/...` 或 UNC `\\host\share`
final RegExp _winAbsRe = RegExp(r'^[A-Za-z]:[\\/]|^\\\\');

/// 是否绝对路径 (POSIX `/` 开头或 Windows 盘符/UNC)。
/// 之前只认 `/`, Windows 桌面端的 `C:\...` 被当相对路径拼上
/// workspace, 且调用方与预览页各拼一次 → 路径三层嵌套打不开
/// (真机截图实证)。
bool _isAbsolutePath(String p) => p.startsWith('/') || _winAbsRe.hasMatch(p);

/// 解析 markdown 链接 / 变更文件条目 → (绝对或相对)路径 + 可选行号。
///
/// - `file://` URI → 去掉 scheme 得本地路径 (含 file:///C:/... 盘符形态)
/// - 绝对路径 (POSIX/Windows) → 原样; 尾缀 `:42` 解析为初始行号并剥离
/// - 相对路径 → 与 [workspace] 拼接 (剥离开头 `./`); 已带 workspace
///   前缀时不重复拼 (幂等, 调用方与预览页都会解析一次)
FileLinkTarget parseFileLinkTarget(String raw, {String? workspace}) {
  var p = raw.trim();

  // file:// URI → 去掉 scheme 得本地路径
  if (p.startsWith('file://')) {
    p = p.substring('file://'.length);
    // file:///C:/... → /C:/... → C:/...
    if (p.length >= 3 && p[0] == '/' && _winAbsRe.hasMatch(p.substring(1))) {
      p = p.substring(1);
    }
  }

  // 尾缀 :42 → 行号 (绝对路径才处理; 盘符冒号在开头, 不会被尾缀正则误伤)
  int? line;
  if (_isAbsolutePath(p)) {
    final m = _lineSuffixRe.firstMatch(p);
    if (m != null) {
      line = int.tryParse(m.group(1)!);
      p = p.substring(0, m.start);
    }
  }

  // 相对路径 → 与 workspace 拼接
  final ws = (workspace ?? '').trim();
  if (!_isAbsolutePath(p) && ws.isNotEmpty) {
    var rel = p;
    while (rel.startsWith('./') || rel.startsWith('.\\')) {
      rel = rel.substring(2);
    }
    // 幂等: 已经拼过 workspace 前缀 (分隔符两种写法都认) 不再拼
    final normP = p.replaceAll('\\', '/');
    final normWs = ws.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    if (normP != normWs && !normP.startsWith('$normWs/')) {
      final sep = ws.contains('\\') && !ws.contains('/') ? '\\' : '/';
      final relNorm = sep == '\\' ? rel.replaceAll('/', '\\') : rel;
      p = ws.endsWith(sep) ? '$ws$relNorm' : '$ws$sep$relNorm';
    }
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
  final lines = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');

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
  /// Legacy text RPC page size, not the configurable source-preview cap.
  static const int _firstTextPageBytes = 256 * 1024;
  bool get _isMarkdown {
    final path = _target.path.toLowerCase();
    return path.endsWith('.md') || path.endsWith('.markdown');
  }

  /// 超过此长度不做语法高亮 (highlight 分词 + 巨量 TextSpan 会卡帧),
  /// 回退纯等宽文本; readTextFile 首读上限即 [_firstTextPageBytes]。
  static const int _highlightMaxBytes = 96 * 1024;

  late Future<String> _future = _load();
  late bool _showSource =
      _kind == null ||
      (_kind == NativePreviewKind.html &&
          (widget.line ?? _target.line) != null);
  bool _openingPreview = false;
  String? _previewError;
  bool _openedPreview = false;

  static final Future<Uint8List?> _shareSymbol = _loadShareSymbol();

  static Future<Uint8List?> _loadShareSymbol() async {
    try {
      return await iosFilePreviewChannel.invokeMethod<Uint8List>('shareSymbol');
    } catch (_) {
      return null;
    }
  }

  NativePreviewKind? get _kind => defaultTargetPlatform == TargetPlatform.iOS
      ? nativePreviewKind(_target.path)
      : null;

  @override
  void initState() {
    super.initState();
    if (!_showSource) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_showSource) _openNativePreview();
      });
    }
  }

  Future<void> _openNativePreview({bool external = false}) async {
    final kind = _kind;
    if ((!external && kind == null) || _openingPreview) return;
    setState(() {
      _openingPreview = true;
      _previewError = null;
    });
    Directory? scratch;
    try {
      final isHtml = !external && kind == NativePreviewKind.html;
      if (!mounted || (isHtml && _showSource)) return;
      final client = ref.read(relayClientProvider);
      if (client == null) {
        throw const RemotePreviewException('未连接桌面端，无法读取文件');
      }
      final path = _target.path;
      bool current() =>
          mounted && identical(ref.read(relayClientProvider), client);
      File? downloaded;
      Object? downloadError;
      try {
        final directory = await Directory.systemTemp.createTemp(
          'zcode-preview-',
        );
        scratch = directory;
        final dest = File('${directory.path}/${previewBasename(path)}');
        await downloadPreviewFile(
          remotePath: path,
          destination: dest,
          isActive: current,
          call: (method, arguments) async {
            final response = await client.rpcCall('file', method, [arguments]);
            if (!response.isOk) {
              throw const RemotePreviewException('桌面端暂不能读取此文件的原始字节');
            }
            return response.body;
          },
        );
        downloaded = dest;
      } catch (error) {
        if (!isHtml) rethrow;
        downloadError = error;
      }
      if (!current()) return;

      final String? result;
      if (isHtml) {
        // Prefer the complete temporary file, not the bounded text reader used
        // by the source tab. Legacy bridges can still render intact small text.
        String? legacyHtml;
        if (downloaded == null) {
          legacyHtml = await _load(legacyOnly: true);
          if (!current()) return;
          if (_truncatedByServer || legacyHtml.length > _firstTextPageBytes) {
            if (downloadError is RemotePreviewException &&
                downloadError.message.contains('32 MB')) {
              throw downloadError;
            }
            throw const RemotePreviewException('桌面端未返回完整网页，无法渲染');
          }
          if (legacyHtml.isEmpty) {
            throw const RemotePreviewException('文件为空');
          }
        }
        result = await iosFilePreviewChannel.invokeMethod<String>('openHtml', {
          if (downloaded != null) 'path': downloaded.path,
          if (legacyHtml != null) 'html': legacyHtml,
        });
      } else if (downloaded != null) {
        result = await iosFilePreviewChannel
            .invokeMethod<String>(external ? 'shareFile' : 'openMedia', {
              'path': downloaded.path,
              if (!external) 'image': kind == NativePreviewKind.image,
            });
      } else {
        throw const RemotePreviewException('原文件不可用');
      }
      if (!mounted) return;
      if (result == 'back' && await Navigator.of(context).maybePop()) return;
      if (!mounted) return;
      setState(() {
        _openedPreview = true;
        if (result == 'source') _showSource = true;
      });
    } catch (e) {
      if (!mounted) return;
      final message = e is RemotePreviewException
          ? e.message
          : e is PlatformException
          ? (e.message ?? '系统无法打开该文件')
          : '无法打开文件，请重试';
      setState(() => _previewError = message);
      if (external && _showSource) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (scratch != null) {
        try {
          await scratch.delete(recursive: true);
        } on FileSystemException {
          // 系统可随时清理临时目录。
        }
      }
      if (mounted) setState(() => _openingPreview = false);
    }
  }

  Widget _nativePreviewStatus() {
    if (_openingPreview || (!_openedPreview && _previewError == null)) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_previewError case final error?)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Text(error, textAlign: TextAlign.center),
            ),
          FilledButton(
            onPressed: () {
              if (_kind == NativePreviewKind.html && _previewError != null) {
                _future = _load();
              }
              _openNativePreview();
            },
            child: Text(_previewError == null ? '打开预览' : '重试'),
          ),
          if (_previewError != null)
            TextButton(
              onPressed: () => _openNativePreview(external: true),
              child: const Text('用其他 App 打开'),
            ),
        ],
      ),
    );
  }

  final ScrollController _scroll = ScrollController();

  /// 服务端截断标志 (readTextFile 响应 truncated:true = 文件超 [_firstTextPageBytes],
  /// 网页 bundle vIn 同语义; 内容端续读走 file/readFileRange, App 暂只提示)。
  bool _truncatedByServer = false;

  /// 解析后的目标路径
  FileLinkTarget get _target =>
      parseFileLinkTarget(widget.path, workspace: widget.workspace);

  List<String> _sourcePages = const [];
  int _activeSourcePage = 0;
  int _relativeInitialLine = 1;
  bool _initialJumpDone = false;
  String _readLimitLabel = '';
  bool _onlyFirstPage = false;

  Future<String> _load({bool legacyOnly = false}) async {
    final client = ref.read(relayClientProvider);
    if (client == null) throw Exception('未连接桌面端，无法读取文件');
    final path = _target.path;
    final units = ref.read(sourcePreviewLimitProvider);
    bool current() =>
        mounted && identical(ref.read(relayClientProvider), client);
    Future<Object?> call(String method, Map<String, Object> args) async {
      final resp = await client.rpcCall('file', method, [args]);
      if (!resp.isOk) throw Exception(resp.errorMessage ?? '读取失败');
      return resp.body;
    }

    final body = await call('readTextFile', {
      'path': path,
      'offset': 0,
      'length': _firstTextPageBytes,
    });
    if (body is! Map || body['content'] is! String) {
      throw Exception('响应格式异常');
    }
    var content = body['content'] as String;
    var truncated = body['truncated'] == true;
    var onlyFirstPage = false;
    if (!legacyOnly && !_isMarkdown && truncated && units > 1 && current()) {
      try {
        final extended = await readSourcePrefix(
          remotePath: path,
          limit: units * kSourcePreviewChunkBytes,
          call: call,
          isActive: current,
        );
        content = extended.text;
        truncated = extended.truncated;
      } catch (_) {
        // Older bridges may only support the initial text RPC.
        onlyFirstPage = true;
      }
    }
    if (current()) {
      _truncatedByServer = truncated;
      if (!legacyOnly) {
        _onlyFirstPage = onlyFirstPage;
        _readLimitLabel = sourcePreviewLimitLabel(units);
        _setSourcePages(content);
      }
    }
    return content;
  }

  void _setSourcePages(String content) {
    _sourcePages = _isMarkdown ? const [] : paginatePreviewSource(content);
    _activeSourcePage = 0;
    _relativeInitialLine = widget.line ?? _target.line ?? 1;
    _initialJumpDone = false;
    for (var i = 0; i < _sourcePages.length; i++) {
      final lines = '\n'.allMatches(_sourcePages[i]).length;
      if (_relativeInitialLine <= lines ||
          (_relativeInitialLine == lines + 1 &&
              !_sourcePages[i].endsWith('\n')) ||
          i == _sourcePages.length - 1) {
        _activeSourcePage = i;
        break;
      }
      _relativeInitialLine -= lines;
    }
  }

  void _selectSourcePage(int index) {
    setState(() {
      _activeSourcePage = index;
      _initialJumpDone = true;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _retry() {
    setState(() => _future = _load());
  }

  /// 按初始行号跳转: 高亮视图无固定行高, 用比例估算 (line/总行数)
  void _jumpToLine() {
    if (_initialJumpDone || _relativeInitialLine <= 1 || !_scroll.hasClients) {
      return;
    }
    _initialJumpDone = true;
    final max = _scroll.position.maxScrollExtent;
    final total = '\n'.allMatches(_sourcePages[_activeSourcePage]).length + 1;
    if (max <= 0) return;
    final offset = (_relativeInitialLine - 1) / total * max;
    _scroll.jumpTo(offset.clamp(0.0, max));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _target.path.isEmpty
        ? '(未指定路径)'
        : _target.path.split(RegExp(r'[/\\]')).last;

    return Scaffold(
      appBar: AppBar(
        leading: ChatToolPanel.backButton(context),
        // 长按标题查看完整路径
        title: GestureDetector(
          onLongPress: () => _showFullPath(context),
          child: Text(name),
        ),
        actions: [
          if (ChatToolPanel.closeButton(context) case final Widget close) close,
          if (defaultTargetPlatform == TargetPlatform.iOS)
            FutureBuilder<Uint8List?>(
              future: _shareSymbol,
              builder: (context, snapshot) {
                final image = snapshot.data;
                final onPressed = _openingPreview
                    ? null
                    : () => _openNativePreview(external: true);
                if (image == null || image.isEmpty) {
                  return TextButton(
                    onPressed: onPressed,
                    child: const Text('分享'),
                  );
                }
                return IconButton(
                  tooltip: '分享',
                  iconSize: 19,
                  onPressed: onPressed,
                  icon: ImageIcon(MemoryImage(image)),
                );
              },
            ),
          if (_kind == NativePreviewKind.html)
            IconButton(
              tooltip: _showSource ? '预览网页' : '查看源码',
              iconSize: 18,
              onPressed: _openingPreview
                  ? null
                  : () {
                      final wasSource = _showSource;
                      setState(() => _showSource = !wasSource);
                      if (wasSource) _openNativePreview();
                    },
              icon: Icon(
                _showSource ? Icons.language_rounded : Icons.code_rounded,
              ),
            ),
        ],
      ),
      body: !_showSource
          ? _nativePreviewStatus()
          : FutureBuilder<String>(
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

  /// 正文: 语法高亮 (扩展名映射语言) + 横向滚动; 超长回退纯文本。
  Widget _contentView(ThemeData theme, String content) {
    if (_isMarkdown) return _markdownView(theme, content);
    final text = _sourcePages.isEmpty
        ? content
        : _sourcePages[_activeSourcePage];
    final truncated = _truncatedByServer;
    if (_sourcePages.isNotEmpty && !_initialJumpDone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToLine();
      });
    }
    final isDark = theme.brightness == Brightness.dark;
    final lang = text.length <= _highlightMaxBytes
        ? codeLangOf(_target.path)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (truncated)
          Container(
            width: double.infinity,
            color: AppColors.warningContainer,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Text(
              _onlyFirstPage
                  ? '桌面端只返回了首段源码'
                  : '已显示前 $_readLimitLabel 源码，可在设置中调整上限',
              style: const TextStyle(
                fontSize: AppTextSizes.caption,
                color: AppColors.warning,
              ),
            ),
          ),
        if (_sourcePages.length > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: _activeSourcePage > 0
                    ? () => _selectSourcePage(_activeSourcePage - 1)
                    : null,
                child: const Text('上一页'),
              ),
              Text('${_activeSourcePage + 1} / ${_sourcePages.length}'),
              TextButton(
                onPressed: _activeSourcePage + 1 < _sourcePages.length
                    ? () => _selectSourcePage(_activeSourcePage + 1)
                    : null,
                child: const Text('下一页'),
              ),
            ],
          ),
        Expanded(
          child: lang != null
              ? SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  // 内层横向: 长行不折行, 对齐聊天气泡代码块交互
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: CodeHighlightView(
                      code: text,
                      language: lang,
                      isDark: isDark,
                    ),
                  ),
                )
              : SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: SelectableText(
                    text,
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
    var truncated = _truncatedByServer;
    if (text.length > _firstTextPageBytes) {
      text = text.substring(0, _firstTextPageBytes);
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('暂不支持该链接类型')));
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

/// 扩展名/文件名 → highlight 语言 id; 未知返回 null (回退纯文本,
/// CodeHighlightView 内部亦会二次校验注册表)。
String? codeLangOf(String path) {
  final name = path.split('/').last.toLowerCase();
  const byName = {
    'dockerfile': 'dockerfile',
    'makefile': 'makefile',
    '.gitignore': 'bash',
    '.zshrc': 'bash',
    '.bashrc': 'bash',
    'pubspec.yaml': 'yaml',
    'analysis_options.yaml': 'yaml',
  };
  if (byName.containsKey(name)) return byName[name];
  final ext = name.contains('.') ? name.split('.').last : '';
  const byExt = {
    'dart': 'dart',
    'py': 'python',
    'js': 'javascript',
    'mjs': 'javascript',
    'cjs': 'javascript',
    'jsx': 'javascript',
    'ts': 'typescript',
    'tsx': 'typescript',
    'java': 'java',
    'kt': 'kotlin',
    'kts': 'kotlin',
    'go': 'go',
    'rs': 'rust',
    'c': 'c',
    'h': 'c',
    'cpp': 'cpp',
    'cc': 'cpp',
    'cxx': 'cpp',
    'hpp': 'cpp',
    'cs': 'csharp',
    'swift': 'swift',
    'rb': 'ruby',
    'php': 'php',
    'json': 'json',
    'yaml': 'yaml',
    'yml': 'yaml',
    'toml': 'ini',
    'ini': 'ini',
    'cfg': 'ini',
    'conf': 'ini',
    'xml': 'xml',
    'html': 'xml',
    'htm': 'xml',
    'vue': 'xml',
    'svg': 'xml',
    'css': 'css',
    'scss': 'scss',
    'md': 'markdown',
    'sql': 'sql',
    'sh': 'bash',
    'bash': 'bash',
    'zsh': 'bash',
    'gradle': 'groovy',
    'lua': 'lua',
    'pl': 'perl',
    'proto': 'protobuf',
    'cmake': 'cmake',
    'diff': 'diff',
    'patch': 'diff',
    'log': 'plaintext',
    'txt': 'plaintext',
  };
  return byExt[ext];
}
