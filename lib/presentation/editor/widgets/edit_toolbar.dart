import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/project_controller.dart';
import '../../../domain/action_record.dart';
import '../../../domain/edit_command.dart';
import '../../../domain/trim_range.dart';

/// 底部编辑工具栏（PRD §5.4）：非破坏式指令，导出时由原生引擎按序渲染。
class EditToolbar extends StatelessWidget {
  const EditToolbar({super.key, required this.controller});

  final ProjectController controller;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<_Tool> tools = <_Tool>[
      const _Tool(Icons.crop_rounded, '保留选区', EditCommandType.keepRange),
      const _Tool(Icons.delete_outline_rounded, '删除选区', EditCommandType.deleteRange),
      const _Tool(Icons.volume_off_outlined, '静音选区', EditCommandType.mute),
      const _Tool(Icons.volume_up_outlined, '音量增益', EditCommandType.gain),
      const _Tool(Icons.trending_up_rounded, '淡入', EditCommandType.fadeIn),
      const _Tool(Icons.trending_down_rounded, '淡出', EditCommandType.fadeOut),
      const _Tool(Icons.select_all_rounded, '全选', null),
    ];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        for (final _Tool tool in tools)
          SizedBox(
            width: 76,
            height: 68,
            child: Material(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => unawaited(_apply(context, tool)),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(tool.icon, size: 22, color: scheme.primary),
                    const SizedBox(height: 4),
                    Text(tool.label, style: Theme.of(context).textTheme.labelSmall),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _apply(BuildContext context, _Tool tool) async {
    // 「全选」直接调整双滑轴，不产生编辑指令。
    if (tool.type == null) {
      controller.setRange(TrimRange.full(controller.durationMs));
      controller.noteAction(const ActionRecord(
        kind: ActionKind.selectAll,
        title: '已全选整段音频',
      ));
      if (context.mounted) _hint(context, '已选中整段音频');
      return;
    }
    final range = controller.range;
    Map<String, num> params = <String, num>{};
    String detail = tool.label;
    switch (tool.type) {
      case EditCommandType.keepRange:
      case EditCommandType.deleteRange:
      case EditCommandType.mute:
        params = <String, num>{'startMs': range.startMs, 'endMs': range.endMs};
      case EditCommandType.gain:
        final double? db = await _askValue(
          context,
          title: '音量增益',
          initial: 3,
          min: -12,
          max: 12,
          divisions: 24,
          unit: 'dB',
        );
        if (db == null) {
          if (context.mounted) _cancelled(context, tool.label);
          return;
        }
        params = <String, num>{'db': db};
        detail = '音量增益 ${db > 0 ? '+' : ''}${db.toStringAsFixed(0)} dB';
      case EditCommandType.fadeIn:
      case EditCommandType.fadeOut:
        final double? seconds = await _askValue(
          context,
          title: '${tool.label}时长',
          initial: 1.5,
          min: 0.2,
          max: 10,
          divisions: 49,
          unit: '秒',
        );
        if (seconds == null) {
          if (context.mounted) _cancelled(context, tool.label);
          return;
        }
        params = <String, num>{'seconds': seconds};
        detail = '${tool.label} ${seconds.toStringAsFixed(1)} 秒';
      default:
        return;
    }
    controller.applyCommand(EditCommand(type: tool.type!, params: params));
    if (context.mounted) _hint(context, '已添加「$detail」· 导出时生效，可撤销');
  }

  void _cancelled(BuildContext context, String label) {
    controller.noteAction(ActionRecord(
      kind: ActionKind.cancel,
      title: '已取消「$label」',
      detail: '未做任何修改',
    ));
    if (context.mounted) _hint(context, '已取消，未做任何修改');
  }

  Future<double?> _askValue(
    BuildContext context, {
    required String title,
    required double initial,
    required double min,
    required double max,
    required int divisions,
    required String unit,
  }) {
    return showDialog<double>(
      context: context,
      builder: (BuildContext ctx) => _ValueDialog(
        title: title,
        initial: initial,
        min: min,
        max: max,
        divisions: divisions,
        unit: unit,
      ),
    );
  }

  void _hint(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }
}

class _ValueDialog extends StatefulWidget {
  const _ValueDialog({
    required this.title,
    required this.initial,
    required this.min,
    required this.max,
    required this.divisions,
    required this.unit,
  });

  final String title;
  final double initial;
  final double min;
  final double max;
  final int divisions;
  final String unit;

  @override
  State<_ValueDialog> createState() => _ValueDialogState();
}

class _ValueDialogState extends State<_ValueDialog> {
  late double _value = widget.initial;

  @override
  Widget build(BuildContext context) {
    final String shown = widget.unit == 'dB'
        ? '${_value > 0 ? '+' : ''}${_value.toStringAsFixed(0)} ${widget.unit}'
        : '${_value.toStringAsFixed(1)} ${widget.unit}';
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(shown, style: Theme.of(context).textTheme.headlineSmall),
          Slider(
            value: _value.clamp(widget.min, widget.max).toDouble(),
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            label: shown,
            onChanged: (double v) => setState(() => _value = v),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_value),
          child: const Text('应用'),
        ),
      ],
    );
  }
}

class _Tool {
  const _Tool(this.icon, this.label, this.type);

  final IconData icon;
  final String label;
  /// null 表示「全选」这类直接调整选区的动作，不生成编辑指令。
  final EditCommandType? type;
}
