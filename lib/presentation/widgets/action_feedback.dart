import 'package:flutter/material.dart';

import '../../domain/action_record.dart';

/// 操作类型的图标（PRD §16.1：删除/静音/取消/撤销都要有可见反馈）。
IconData actionIcon(ActionKind kind) => switch (kind) {
      ActionKind.delete => Icons.delete_sweep_rounded,
      ActionKind.mute => Icons.volume_off_rounded,
      ActionKind.keep => Icons.content_cut_rounded,
      ActionKind.gain => Icons.tune_rounded,
      ActionKind.fadeIn => Icons.north_east_rounded,
      ActionKind.fadeOut => Icons.south_east_rounded,
      ActionKind.split => Icons.call_split_rounded,
      ActionKind.copy => Icons.copy_all_rounded,
      ActionKind.paste => Icons.content_paste_rounded,
      ActionKind.duplicate => Icons.control_point_duplicate_rounded,
      ActionKind.selectAll => Icons.select_all_rounded,
      ActionKind.clearSelection => Icons.deselect_rounded,
      ActionKind.cancel => Icons.block_rounded,
      ActionKind.undo => Icons.undo_rounded,
      ActionKind.redo => Icons.redo_rounded,
      ActionKind.add => Icons.add_circle_outline_rounded,
      ActionKind.remove => Icons.remove_circle_outline_rounded,
      ActionKind.zoom => Icons.zoom_in_rounded,
      ActionKind.info => Icons.info_outline_rounded,
    };

/// 操作条配色：删除用 error，静音/取消用中性，其余用主色。
Color actionColor(ColorScheme scheme, ActionKind kind) {
  if (kind.destructive) return scheme.error;
  if (kind == ActionKind.mute || kind == ActionKind.cancel ||
      kind == ActionKind.clearSelection || kind == ActionKind.undo) {
    return scheme.onSurfaceVariant;
  }
  return scheme.primary;
}

/// 顶部操作反馈条：显示最近一次操作的类型、范围、参数，并提供撤销/历史/关闭。
class ActionFeedbackBanner extends StatelessWidget {
  const ActionFeedbackBanner({
    super.key,
    required this.action,
    required this.canUndo,
    required this.onUndo,
    required this.onDismiss,
    this.onHistory,
    this.historyCount = 0,
  });

  final ActionRecord? action;
  final bool canUndo;
  final VoidCallback onUndo;
  final VoidCallback onDismiss;
  final VoidCallback? onHistory;
  final int historyCount;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final ActionRecord? current = action;
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      alignment: Alignment.topCenter,
      child: current == null
          ? const SizedBox(width: double.infinity, height: 0)
          : Padding(
              padding: const EdgeInsets.fromLTRB(0, 0, 0, 6),
              child: Semantics(
                container: true,
                label: '操作反馈：${current.title} ${current.detail}',
                child: Material(
                  color: actionColor(scheme, current.kind).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                    child: Row(
                      children: <Widget>[
                        Icon(actionIcon(current.kind),
                            size: 20, color: actionColor(scheme, current.kind)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(current.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: actionColor(scheme, current.kind),
                                  )),
                              if (current.detail.isNotEmpty || current.hasRange)
                                Text(
                                  <String>[
                                    if (current.hasRange) current.rangeLabel,
                                    if (current.detail.isNotEmpty) current.detail,
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall
                                      ?.copyWith(color: scheme.onSurfaceVariant),
                                ),
                            ],
                          ),
                        ),
                        if (current.undoable && canUndo)
                          TextButton.icon(
                            onPressed: onUndo,
                            icon: const Icon(Icons.undo_rounded, size: 16),
                            label: const Text('撤销'),
                            style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 6)),
                          ),
                        if (onHistory != null && historyCount > 1)
                          IconButton(
                            tooltip: '操作记录 ($historyCount)',
                            icon: const Icon(Icons.history_rounded, size: 18),
                            visualDensity: VisualDensity.compact,
                            onPressed: onHistory,
                          ),
                        IconButton(
                          tooltip: '关闭反馈',
                          icon: const Icon(Icons.close_rounded, size: 16),
                          visualDensity: VisualDensity.compact,
                          onPressed: onDismiss,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// 最近操作记录（底部弹层）：每次删除/静音/取消/撤销都可回看。
Future<void> showActionHistory(
  BuildContext context, {
  required String title,
  required List<ActionRecord> history,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext ctx) {
      final ThemeData theme = Theme.of(ctx);
      final ColorScheme scheme = theme.colorScheme;
      final List<ActionRecord> items = history.reversed.toList();
      return SafeArea(
        child: SizedBox(
          height: 380,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.history_rounded, size: 20),
                    const SizedBox(width: 8),
                    Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const Spacer(),
                    Text('${items.length} 条',
                        style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: items.isEmpty
                    ? const Center(child: Text('暂无操作记录'))
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (BuildContext c, int i) {
                          final ActionRecord item = items[i];
                          return ListTile(
                            dense: true,
                            leading: Icon(actionIcon(item.kind),
                                size: 20, color: actionColor(scheme, item.kind)),
                            title: Text(item.title, style: theme.textTheme.bodyMedium),
                            subtitle: item.detail.isEmpty && !item.hasRange
                                ? null
                                : Text(
                                    <String>[
                                      if (item.hasRange) item.rangeLabel,
                                      if (item.detail.isNotEmpty) item.detail,
                                    ].join(' · '),
                                    style: theme.textTheme.labelSmall
                                        ?.copyWith(color: scheme.onSurfaceVariant),
                                  ),
                            trailing: Text('${items.length - i}',
                                style: theme.textTheme.labelSmall
                                    ?.copyWith(color: scheme.onSurfaceVariant)),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
