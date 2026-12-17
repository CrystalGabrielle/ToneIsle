import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/project_controller.dart';
import '../../domain/edit_command.dart';
import '../../domain/edit_timeline.dart';
import '../../domain/export_spec.dart';
import '../../domain/trim_range.dart';
import '../../utils/file_naming.dart';
import '../../utils/time_format.dart';

/// 导出配置对话框（PRD §5.3.2 / 附录 A）。
/// 核心：明确「另存为」与「覆盖源文件」二选一，覆盖需二次确认并自动生成备份。
Future<void> showExportSheet(BuildContext context, ProjectController controller) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext ctx) => ExportSheet(controller: controller),
  );
}

class ExportSheet extends StatefulWidget {
  const ExportSheet({super.key, required this.controller});

  final ProjectController controller;

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  late ExportFormat _format;
  late int _bitrate;
  int _sampleRate = 0;
  double _speed = 1;
  WriteStrategy _strategy = WriteStrategy.saveAs;
  late final TextEditingController _nameField;

  @override
  void initState() {
    super.initState();
    // 初始值来自已持久化的设置，用户在面板内的改动只影响本次导出。
    _format = widget.controller.settings.defaultFormat;
    _bitrate = widget.controller.settings.defaultBitrate;
    _nameField = TextEditingController(
      text: buildExportFileName(
        widget.controller.source?.displayName ?? '音频',
        _format,
        DateTime.now(),
      ),
    );
  }

  @override
  void dispose() {
    _nameField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final ProjectController c = widget.controller;
    final TrimRange exportRange = _exportRange();
    final ExportSpec preview = _buildSpec();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '导出',
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                '${formatTimecode(exportRange.startMs)} → ${formatTimecode(exportRange.endMs)} · 时长 ${formatTimecode(exportRange.lengthMs)}',
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 18),
              Text('输出格式', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ExportFormat>(
                  showSelectedIcon: false,
                  selected: <ExportFormat>{_format},
                  onSelectionChanged: (Set<ExportFormat> selected) {
                    setState(() {
                      _format = selected.first;
                      final String old = _nameField.text;
                      final int dot = old.lastIndexOf('.');
                      _nameField.text = '${dot > 0 ? old.substring(0, dot) : old}.${_format.extension}';
                    });
                  },
                  segments: ExportFormat.values
                      .map((ExportFormat f) => ButtonSegment<ExportFormat>(value: f, label: Text(f.label)))
                      .toList(),
                ),
              ),
              const SizedBox(height: 14),
              if (_format.supportsBitrate) ...<Widget>[
                Text('码率', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: const <int>[128, 192, 256, 320]
                      .map((int b) => ChoiceChip(
                            label: Text('$b kbps'),
                            selected: _bitrate == b,
                            onSelected: (bool v) => setState(() => _bitrate = b),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 14),
              ],
              Row(
                children: <Widget>[
                  Text('采样率', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  DropdownButton<int>(
                    value: _sampleRate,
                    underline: const SizedBox.shrink(),
                    items: const <DropdownMenuItem<int>>[
                      DropdownMenuItem<int>(value: 0, child: Text('保持源文件')),
                      DropdownMenuItem<int>(value: 44100, child: Text('44.1 kHz')),
                      DropdownMenuItem<int>(value: 48000, child: Text('48 kHz')),
                    ],
                    onChanged: (int? v) => setState(() => _sampleRate = v ?? 0),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text('播放速度', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: const <double>[0.5, 0.75, 1, 1.25, 1.5, 2]
                    .map((double s) => ChoiceChip(
                          label: Text('${s == 1 ? '1' : s.toString()}×'),
                          selected: _speed == s,
                          onSelected: (bool v) => setState(() => _speed = s),
                        ))
                    .toList(),
              ),
              const Divider(height: 24),
              Text('保存到', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Card(
                elevation: 0,
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                child: Column(
                  children: <Widget>[
                    _StrategyTile(
                      selected: _strategy == WriteStrategy.saveAs,
                      title: '另存为新文件（推荐）',
                      subtitle: '原始文件不会被修改',
                      onTap: () => setState(() => _strategy = WriteStrategy.saveAs),
                    ),
                    _StrategyTile(
                      selected: _strategy == WriteStrategy.overwrite,
                      title: '覆盖源文件',
                      subtitle: '将替换 ${c.source?.displayName ?? '原文件'} 的原始内容，自动生成备份',
                      onTap: () => setState(() => _strategy = WriteStrategy.overwrite),
                      warning: true,
                    ),
                  ],
                ),
              ),
              if (_strategy == WriteStrategy.saveAs) ...<Widget>[
                const SizedBox(height: 12),
                TextField(
                  controller: _nameField,
                  decoration: const InputDecoration(
                    labelText: '文件名',
                    helperText: '将通过系统文件选择器选择保存位置',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.edit_note_rounded),
                  ),
                ),
              ] else ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(Icons.warning_amber_rounded, size: 18, color: scheme.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '覆盖前会生成 .toneisle_backup 备份，可在最近文件中一键恢复；若原文件不可写将自动降级为「另存为」。',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Icon(Icons.data_usage_rounded, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Text('输出时长 ${formatTimecode(preview.outputDurationMs)} · 预计大小 ${formatFileSize(preview.estimateSizeBytes())}',
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
              const SizedBox(height: 18),
              AnimatedBuilder(
                animation: c,
                builder: (BuildContext ctx, Widget? child) {
                  if (c.exportState == ExportState.running) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        LinearProgressIndicator(value: c.exportProgress),
                        const SizedBox(height: 6),
                        Text('正在导出 ${(c.exportProgress * 100).toStringAsFixed(0)}%',
                            style: theme.textTheme.bodySmall),
                        const SizedBox(height: 12),
                      ],
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        if (widget.controller.exportState == ExportState.running) {
                          widget.controller.cancelExport();
                        } else {
                          Navigator.of(context).pop();
                        }
                      },
                      child: Text(widget.controller.exportState == ExportState.running ? '取消导出' : '取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: widget.controller.exportState == ExportState.running ? null : _submit,
                      icon: const Icon(Icons.ios_share_rounded),
                      label: const Text('开始导出'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('导出在本地完成：先写临时文件并校验，再按所选策略写回，失败会自动回滚。',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }

  /// 和多轨一样默认导出整段。已删除的片段仍由时间轴解析排除。
  TrimRange _exportRange() => TrimRange.full(widget.controller.durationMs);

  ExportSpec _buildSpec({String? targetUri}) {
    final ProjectController c = widget.controller;
    final TrimRange range = _exportRange();
    return ExportSpec(
      projectId: c.project?.id ?? '',
      range: range,
      format: _format,
      bitrateKbps: _bitrate,
      strategy: _strategy,
      durationMs: c.durationMs,
      fileName: _strategy == WriteStrategy.saveAs
          ? _nameField.text.trim()
          : (c.source?.displayName ?? '音频'),
      sourceUri: c.source?.uri ?? '',
      targetUri: targetUri,
      sampleRate: _sampleRate,
      speed: _speed,
      commands: c.commands
          .map((EditCommand cmd) => <String, Object?>{
                'type': cmd.type.name,
                'params': cmd.params,
              })
          .toList(),
      segments: EditTimeline.resolve(
        durationMs: c.durationMs,
        commands: c.commands,
        range: range,
      ).map((TimelineSegment s) => s.toMap()).toList(),
    );
  }

  Future<void> _submit() async {
    final ExportSpec spec = _buildSpec();
    final int freeBytes = await widget.controller.fileService.freeBytes();
    if (!mounted) return;
    final String? error = spec.validate(freeBytes: freeBytes);
    if (error != null) {
      _snack(error);
      return;
    }
    if (spec.strategy == WriteStrategy.overwrite) {
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          icon: const Icon(Icons.warning_amber_rounded),
          title: const Text('确认覆盖原文件？'),
          content: Text(
            '确认覆盖「${widget.controller.source?.displayName ?? '原文件'}」？'
            '原始内容会被替换，音屿已为你创建备份，可随时恢复。',
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('覆盖原文件'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    String? targetUri = widget.controller.source?.uri;
    if (spec.strategy == WriteStrategy.saveAs) {
      // ACTION_CREATE_DOCUMENT：由用户决定保存位置与文件名，绝不静默覆盖其他文件。
      targetUri = await widget.controller.fileService.createDocument(
        fileName: spec.fileName,
        mime: spec.format.mime,
      );
      if (targetUri == null || targetUri.isEmpty) return;
    }
    if (targetUri == null || targetUri.isEmpty) {
      _snack('原文件位置不可用，请改用「另存为」');
      return;
    }
    final ExportSpec finalSpec = _buildSpec(targetUri: targetUri);
    widget.controller.resetExportState();
    await widget.controller.export(finalSpec);
    if (!mounted) return;
    final ExportState state = widget.controller.exportState;
    if (state == ExportState.success) {
      await _showResult(finalSpec);
    } else if (state == ExportState.failure) {
      if (widget.controller.exportErrorCode == 'E_URI_PERMISSION') {
        // 原文件不可写：自动降级为「另存为」，源文件保持不变（PRD §5.2.2 规则 4）。
        setState(() => _strategy = WriteStrategy.saveAs);
        _snack('原文件不可写，已切换为「另存为」，原文件保持不变');
      } else {
        _snack(widget.controller.exportMessage.isEmpty
            ? '导出失败，工程与选区已保留，可重试或更换格式'
            : widget.controller.exportMessage);
      }
    }
  }

  Future<void> _showResult(ExportSpec spec) async {
    final String target = spec.strategy == WriteStrategy.overwrite
        ? (widget.controller.source?.displayName ?? '原文件')
        : spec.fileName;
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.check_circle_outline_rounded),
        title: const Text('导出完成'),
        content: Text(
          spec.strategy == WriteStrategy.overwrite
              ? '已覆盖「$target」，备份已生成，可在最近文件中一键恢复。'
              : '已另存为「$target」，原始文件保持不变。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('继续编辑'),
          ),
          if (spec.strategy == WriteStrategy.overwrite)
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                unawaited(widget.controller.restoreBackup());
                _snack('已恢复原始文件');
              },
              child: const Text('恢复备份'),
            ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              final bool ok = await widget.controller.fileService.share(
                uri: spec.targetUri ?? '',
                mime: spec.format.mime,
              );
              if (!ok) _snack('分享未成功，可在系统文件管理器中找到该文件');
            },
            child: const Text('分享'),
          ),
        ],
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _StrategyTile extends StatelessWidget {
  const _StrategyTile({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.warning = false,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(
        selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
        color: selected ? (warning ? scheme.error : scheme.primary) : scheme.onSurfaceVariant,
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      onTap: onTap,
    );
  }
}
