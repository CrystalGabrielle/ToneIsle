import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/mix_controller.dart';
import '../../application/project_controller.dart' show ExportState;
import '../../domain/export_spec.dart';
import '../../utils/file_naming.dart';
import '../../utils/time_format.dart';

/// 多轨合成导出面板（PRD §14.3）：把全部音轨混音后另存为一个新文件。
Future<void> showMixExportSheet(
  BuildContext context,
  MixController controller, {
  required ExportFormat defaultFormat,
  required int defaultBitrate,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext ctx) => MixExportSheet(
      controller: controller,
      defaultFormat: defaultFormat,
      defaultBitrate: defaultBitrate,
    ),
  );
}

class MixExportSheet extends StatefulWidget {
  const MixExportSheet({
    super.key,
    required this.controller,
    required this.defaultFormat,
    required this.defaultBitrate,
  });

  final MixController controller;
  final ExportFormat defaultFormat;
  final int defaultBitrate;

  @override
  State<MixExportSheet> createState() => _MixExportSheetState();
}

class _MixExportSheetState extends State<MixExportSheet> {
  late ExportFormat _format;
  late int _bitrate;
  int _sampleRate = 0;
  late final TextEditingController _nameField;

  @override
  void initState() {
    super.initState();
    _format = widget.defaultFormat;
    _bitrate = widget.defaultBitrate;
    _nameField = TextEditingController(
      text: buildExportFileName('多轨合成', _format, DateTime.now()),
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
    final MixController c = widget.controller;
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
              Text('合成导出', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                '${c.tracks.length} 条音轨 / ${c.clipCount} 个片段将混合为 1 个文件'
                ' · 时长 ${formatTimecode(c.outputDurationMs)}',
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 6),
              Text(
                '合成结果另存为新文件，所有原始音频都不会被修改。',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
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
              if (_format.supportsBitrate) ...<Widget>[
                const SizedBox(height: 14),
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
              ],
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Text('采样率', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  DropdownButton<int>(
                    value: _sampleRate,
                    underline: const SizedBox.shrink(),
                    items: const <DropdownMenuItem<int>>[
                      DropdownMenuItem<int>(value: 0, child: Text('自动 (44.1 kHz)')),
                      DropdownMenuItem<int>(value: 44100, child: Text('44.1 kHz')),
                      DropdownMenuItem<int>(value: 48000, child: Text('48 kHz')),
                    ],
                    onChanged: (int? v) => setState(() => _sampleRate = v ?? 0),
                  ),
                ],
              ),
              const Divider(height: 22),
              TextField(
                controller: _nameField,
                decoration: const InputDecoration(
                  labelText: '文件名',
                  helperText: '将通过系统文件选择器选择保存位置',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.edit_note_rounded),
                ),
              ),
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
                        Text('正在合成 ${(c.exportProgress * 100).toStringAsFixed(0)}%',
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
                        if (c.exportState == ExportState.running) {
                          c.cancelExport();
                        } else {
                          Navigator.of(context).pop();
                        }
                      },
                      child: Text(c.exportState == ExportState.running ? '取消合成' : '取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: c.exportState == ExportState.running ? null : () => unawaited(_submit()),
                      icon: const Icon(Icons.merge_type_rounded),
                      label: const Text('开始合成'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('先在本地渲染并校验，再写入你选择的位置；失败不会改动任何原始文件。',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }

  ExportSpec _buildSpec({String? targetUri}) => widget.controller.buildSpec(
        format: _format,
        bitrateKbps: _bitrate,
        fileName: _nameField.text.trim(),
        sampleRate: _sampleRate,
        targetUri: targetUri,
      );

  Future<void> _submit() async {
    final ExportSpec spec = _buildSpec();
    final int freeBytes = await widget.controller.fileService.freeBytes();
    if (!mounted) return;
    final String? error = spec.validate(freeBytes: freeBytes);
    if (error != null) {
      _snack(error);
      return;
    }
    final String? targetUri = await widget.controller.fileService.createDocument(
      fileName: spec.fileName,
      mime: spec.format.mime,
    );
    if (targetUri == null || targetUri.isEmpty) return;
    final ExportSpec finalSpec = _buildSpec(targetUri: targetUri);
    widget.controller.resetExportState();
    await widget.controller.export(finalSpec);
    if (!mounted) return;
    if (widget.controller.exportState == ExportState.success) {
      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
      final String name = finalSpec.fileName;
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text('已导出「$name」')));
    } else if (widget.controller.exportState == ExportState.failure) {
      _snack('合成失败，音轨设置已保留，可重试或更换格式');
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
