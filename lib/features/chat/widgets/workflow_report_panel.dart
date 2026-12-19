import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';

import '../../../core/relay/ios_workflow_report_presenter.dart';
import '../../../core/relay/report_file_session.dart';
import '../../../core/relay/workflow_report_access.dart';
import '../../../core/relay/workflow_report_reader.dart';
import '../../../shared/widgets/chat_tool_panel.dart';

class WorkflowReportPanel extends StatefulWidget {
  const WorkflowReportPanel({super.key, required this.open});
  final WorkflowReportAccess? Function() open;

  @override
  State<WorkflowReportPanel> createState() => _WorkflowReportPanelState();
}

class _WorkflowReportPanelState extends State<WorkflowReportPanel> {
  late Future<({WorkflowReportAccess access, List<WorkflowReportEntry> items})>
  _items;

  @override
  void initState() {
    super.initState();
    _items = _load();
  }

  Future<({WorkflowReportAccess access, List<WorkflowReportEntry> items})>
  _load() async {
    final access = widget.open();
    if (access == null) throw StateError('Workflow report route unavailable');
    return (access: access, items: await access.list());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('工作流报告'),
      leading: ChatToolPanel.backButton(context),
      actions: [
        if (ChatToolPanel.closeButton(context) case final Widget close) close,
      ],
    ),
    body: FutureBuilder(
      future: _items,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data;
        if (data == null || !data.access.isCurrent) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('当前无法读取报告，请确认桌面连接后重试。'),
                TextButton(
                  onPressed: () => setState(() => _items = _load()),
                  child: const Text('重试'),
                ),
              ],
            ),
          );
        }
        if (data.items.isEmpty) {
          return const Center(child: Text('此运行没有可预览的已发布报告。'));
        }
        return ListView(
          children: [
            for (final entry in data.items)
              ListTile(
                title: Text(entry.title),
                subtitle: Text(
                  '版本 ${entry.pin.version}${entry.tooLarge ? ' · 超过 2 MB' : ''}',
                ),
                trailing: entry.tooLarge
                    ? null
                    : const Icon(Icons.chevron_right),
                enabled: !entry.tooLarge,
                onTap: entry.tooLarge
                    ? null
                    : () => Navigator.of(context).push(
                        CupertinoPageRoute<void>(
                          builder: (_) => _WorkflowReportPreview(
                            access: data.access,
                            entry: entry,
                          ),
                        ),
                      ),
              ),
          ],
        );
      },
    ),
  );
}

class _WorkflowReportPreview extends StatefulWidget {
  const _WorkflowReportPreview({required this.access, required this.entry});

  final WorkflowReportAccess access;
  final WorkflowReportEntry entry;

  @override
  State<_WorkflowReportPreview> createState() => _WorkflowReportPreviewState();
}

class _WorkflowReportPreviewState extends State<_WorkflowReportPreview> {
  late final Future<WorkflowReportResult> _result;
  IosWorkflowReportPresenter? _presenter;
  StreamSubscription<void>? _connection;
  bool _presenting = false;
  bool _showSource = false;

  bool get _current => mounted && widget.access.isCurrent;

  @override
  void initState() {
    super.initState();
    _result = widget.access.read(widget.entry);
    _connection = widget.access.connectionChanges.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _connection?.cancel();
    super.dispose();
  }

  Future<void> _present(ReportFileAction action) async {
    final presenter = _presenter;
    if (presenter == null || _presenting || !_current) return;
    setState(() => _presenting = true);
    try {
      final outcome = await presenter.show(action, () => _current);
      if (_current && outcome == HistoricalReportPresentation.source) {
        setState(() => _showSource = true);
      } else if (_current && outcome == HistoricalReportPresentation.back) {
        await Navigator.of(context).maybePop();
      }
    } catch (_) {
      if (_current) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('系统暂时无法打开该报告。')));
      }
    } finally {
      if (mounted) setState(() => _presenting = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _result,
    builder: (context, snapshot) {
      final report = snapshot.data;
      final ready = _current && report?.status == WorkflowReportStatus.ready;
      if (ready) _presenter ??= IosWorkflowReportPresenter.fromReport(report!);
      final content = ready ? report!.content : null;
      return Scaffold(
        appBar: AppBar(
          title: Text(widget.entry.title),
          leading: ChatToolPanel.backButton(context),
          actions: [
            if (ready && _presenter != null)
              IconButton(
                tooltip: '分享原报告',
                onPressed: _presenting
                    ? null
                    : () => _present(ReportFileAction.share),
                icon: const Icon(Icons.ios_share),
              ),
            if (ChatToolPanel.closeButton(context) case final Widget close)
              close,
          ],
        ),
        body: snapshot.connectionState != ConnectionState.done
            ? const Center(child: CircularProgressIndicator())
            : content == null
            ? Center(
                child: Text(
                  report?.status == WorkflowReportStatus.tooLarge
                      ? '报告超过 2 MB，请在桌面端查看。'
                      : '此版本暂时不可读取，请返回后重试。',
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text('已发布版本 ${widget.entry.pin.version}'),
                  if (_presenter != null && report!.mediaType == 'text/html')
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed: _presenting
                            ? null
                            : () => _present(ReportFileAction.preview),
                        icon: const Icon(Icons.visibility_outlined),
                        label: const Text('预览网页'),
                      ),
                    ),
                  if (report!.mediaType == 'text/html')
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () =>
                            setState(() => _showSource = !_showSource),
                        child: Text(_showSource ? '隐藏源码' : '查看源码'),
                      ),
                    ),
                  if (report.mediaType != 'text/html' || _showSource) ...[
                    const SizedBox(height: 12),
                    SelectableText(content),
                  ],
                ],
              ),
      );
    },
  );
}
