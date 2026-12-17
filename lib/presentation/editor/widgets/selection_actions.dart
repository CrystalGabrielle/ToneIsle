import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../application/project_controller.dart';
import '../../../domain/action_record.dart';
import '../../../domain/edit_command.dart';
import '../../../domain/trim_range.dart';
import '../../../utils/time_format.dart';
import '../../widgets/action_feedback.dart';

/// 选区操作条：把最容易误触的「删除选区」做成大按钮 + 二次确认 + 撤销，
/// 并与静音、取消选区并列展示（PRD §16.2）。
class SelectionActionBar extends StatelessWidget {
  const SelectionActionBar({super.key, required this.controller});

  final ProjectController controller;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TrimRange range = controller.range;
    final bool fullRange = range.startMs == 0 && range.endMs >= controller.durationMs;
    final bool canEdit = controller.durationMs > 0 && range.lengthMs >= 100;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.gesture_rounded, size: 16, color: scheme.primary),
                const SizedBox(width: 6),
                Text('选区操作',
                    style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                Text('${formatTimecode(range.startMs)} → ${formatTimecode(range.endMs)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                    )),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                SizedBox(
                  width: 156,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: scheme.errorContainer,
                      foregroundColor: scheme.onErrorContainer,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: canEdit && !fullRange ? () => _confirmDelete(context) : null,
                    icon: const Icon(Icons.delete_sweep_rounded, size: 20),
                    label: const Text('删除选区'),
                  ),
                ),
                SizedBox(
                  width: 132,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                    onPressed: canEdit ? () => _mute(context) : null,
                    icon: const Icon(Icons.volume_off_outlined, size: 18),
                    label: const Text('静音选区'),
                  ),
                ),
                SizedBox(
                  width: 122,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                    onPressed: fullRange
                        ? null
                        : () {
                            controller.setRange(TrimRange.full(controller.durationMs));
                            controller.noteAction(const ActionRecord(
                              kind: ActionKind.cancel,
                              title: '已取消选区',
                              detail: '恢复整段音频',
                            ));
                          },
                    icon: const Icon(Icons.deselect_rounded, size: 18),
                    label: const Text('取消选区'),
                  ),
                ),
              ],
            ),
            if (fullRange)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('先拖动两侧滑轴框选要删除的部分；整段不能删除。',
                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final TrimRange range = controller.range;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => _DeleteConfirmDialog(
        range: range,
        remainingMs: _remainingAfterDelete(range),
      ),
    );
    if (ok != true) {
      controller.noteAction(const ActionRecord(
        kind: ActionKind.cancel,
        title: '已取消删除选区',
        detail: '未做任何修改',
      ));
      return;
    }
    controller.applyCommand(EditCommand(
      type: EditCommandType.deleteRange,
      params: <String, num>{'startMs': range.startMs, 'endMs': range.endMs},
    ));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 4),
        content: Text('已删除 ${formatTimecode(range.startMs)} → ${formatTimecode(range.endMs)}'),
        action: SnackBarAction(label: '撤销', onPressed: controller.undo),
      ));
  }

  void _mute(BuildContext context) {
    final TrimRange range = controller.range;
    controller.applyCommand(EditCommand(
      type: EditCommandType.mute,
      params: <String, num>{'startMs': range.startMs, 'endMs': range.endMs},
    ));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 4),
        content: Text('已静音 ${formatTimecode(range.startMs)} → ${formatTimecode(range.endMs)}'),
        action: SnackBarAction(label: '撤销', onPressed: controller.undo),
      ));
  }

  /// 导出后预计时长：以整段音频为基准扣除已有删除区间与本次删除。
  int _remainingAfterDelete(TrimRange range) {
    int removed = range.lengthMs;
    for (final EditCommand command in controller.commands) {
      if (command.type != EditCommandType.deleteRange) continue;
      final int a = (command.params['startMs'] ?? 0).round();
      final int b = (command.params['endMs'] ?? 0).round();
      removed += math.max(0,
          math.min(controller.durationMs, b) - math.max(0, a));
    }
    return math.max(0, controller.durationMs - removed);
  }
}

class _DeleteConfirmDialog extends StatelessWidget {
  const _DeleteConfirmDialog({required this.range, required this.remainingMs});

  final TrimRange range;
  final int remainingMs;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      icon: Icon(Icons.delete_sweep_rounded, color: theme.colorScheme.error),
      title: const Text('删除这一段选区？'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _Line('区间', '${formatTimecode(range.startMs)} → ${formatTimecode(range.endMs)}'),
          _Line('删除时长', formatTimecode(range.lengthMs)),
          _Line('导出后预计时长', '≈ ${formatTimecode(remainingMs)}'),
          const SizedBox(height: 8),
          Text('原始文件不会被修改；导出时移除该段，可在编辑清单或反馈条撤销。',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.errorContainer,
            foregroundColor: theme.colorScheme.onErrorContainer,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('删除选区'),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Text(label, style: theme.textTheme.bodySmall),
          const Spacer(),
          Text(value,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              )),
        ],
      ),
    );
  }
}

/// 编辑清单：每条非破坏式指令都可见、可单独移除（PRD §16.1）。
class EditHistoryPanel extends StatelessWidget {
  const EditHistoryPanel({super.key, required this.controller});

  final ProjectController controller;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final List<EditCommand> commands = controller.commands;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.list_alt_rounded, size: 17),
                const SizedBox(width: 6),
                Text('编辑清单 · ${commands.length} 条',
                    style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                if (commands.isNotEmpty)
                  TextButton.icon(
                    onPressed: controller.clearCommands,
                    icon: const Icon(Icons.clear_all_rounded, size: 16),
                    label: const Text('清空'),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  ),
              ],
            ),
            if (commands.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 12, 8),
                child: Text('还没有编辑指令。删除/静音后会显示在这里，导出时按顺序生效。',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 210),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (int i = 0; i < commands.length; i++)
                        _CommandTile(
                          index: i,
                          command: commands[i],
                          onRemove: () => controller.removeCommandAt(i),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CommandTile extends StatelessWidget {
  const _CommandTile({
    required this.index,
    required this.command,
    required this.onRemove,
  });

  final int index;
  final EditCommand command;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final ActionKind kind = switch (command.type) {
      EditCommandType.deleteRange => ActionKind.delete,
      EditCommandType.mute => ActionKind.mute,
      EditCommandType.keepRange => ActionKind.keep,
      EditCommandType.gain => ActionKind.gain,
      EditCommandType.fadeIn => ActionKind.fadeIn,
      EditCommandType.fadeOut => ActionKind.fadeOut,
      EditCommandType.split => ActionKind.split,
      EditCommandType.copyPaste => ActionKind.paste,
      EditCommandType.move => ActionKind.paste,
      EditCommandType.append => ActionKind.add,
    };
    final int? start = command.params['startMs']?.round();
    final int? end = command.params['endMs']?.round();
    final num? db = command.params['db'];
    final num? seconds = command.params['seconds'];
    final String detail = <String>[
      if (start != null && end != null)
        '${formatTimecode(start)} → ${formatTimecode(end)}',
      if (db != null) '${db > 0 ? '+' : ''}${db.toStringAsFixed(0)} dB',
      if (seconds != null) '${seconds.toStringAsFixed(1)} 秒',
    ].join(' · ');
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.only(left: 2, right: 0),
      leading: CircleAvatar(
        radius: 11,
        backgroundColor: actionColor(scheme, kind).withValues(alpha: 0.16),
        child: Text('${index + 1}',
            style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10, color: actionColor(scheme, kind), fontWeight: FontWeight.w700)),
      ),
      title: Row(
        children: <Widget>[
          Icon(actionIcon(kind), size: 14, color: actionColor(scheme, kind)),
          const SizedBox(width: 5),
          Text(command.type.label, style: theme.textTheme.bodySmall),
        ],
      ),
      subtitle: detail.isEmpty
          ? null
          : Text(detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
      trailing: IconButton(
        tooltip: '移除此编辑',
        icon: const Icon(Icons.close_rounded, size: 16),
        visualDensity: VisualDensity.compact,
        onPressed: onRemove,
      ),
    );
  }
}
