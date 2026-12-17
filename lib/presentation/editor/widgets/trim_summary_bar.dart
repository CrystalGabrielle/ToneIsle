import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/project_controller.dart';
import '../../../domain/trim_range.dart';
import '../../../utils/time_format.dart';
import '../../widgets/time_coordinate.dart';

/// 选区摘要条：精确时间输入、时长、试听、全选（PRD §5.3.1）。
class TrimSummaryBar extends StatelessWidget {
  const TrimSummaryBar({super.key, required this.controller, required this.onPreview});

  final ProjectController controller;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TrimRange range = controller.range;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                _TimeField(
                  label: '起点',
                  value: formatTimecode(range.startMs),
                  onTap: () => _editTime(
                    context,
                    '设置选区起点',
                    range.startMs,
                    (int ms) => controller.setRange(
                      range.withStart(ms, durationMs: controller.durationMs),
                    ),
                  ),
                ),
                Icon(Icons.arrow_forward_rounded, size: 16, color: scheme.onSurfaceVariant),
                _TimeField(
                  label: '终点',
                  value: formatTimecode(range.endMs),
                  onTap: () => _editTime(
                    context,
                    '设置选区终点',
                    range.endMs,
                    (int ms) => controller.setRange(
                      range.withEnd(ms, durationMs: controller.durationMs),
                    ),
                  ),
                ),
                const Spacer(),
                Chip(
                  label: Text(formatTimecode(range.lengthMs)),
                  backgroundColor: scheme.primaryContainer,
                  labelStyle: TextStyle(
                    color: scheme.onPrimaryContainer,
                    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                _ZoomButton(
                  tooltip: '缩小',
                  icon: Icons.zoom_out_rounded,
                  onPressed: () => controller.zoomTo(
                    controller.zoom / 2,
                    controller.viewportStartMs,
                  ),
                ),
                Text(
                  '${controller.zoom.toStringAsFixed(1)}×',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
                _ZoomButton(
                  tooltip: '放大',
                  icon: Icons.zoom_in_rounded,
                  onPressed: () => controller.zoomTo(
                    controller.zoom * 2,
                    controller.viewportStartMs,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: onPreview,
                  icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                  label: const Text('试听选区'),
                ),
                TextButton.icon(
                  onPressed: () => controller.setRange(
                    TrimRange.full(controller.durationMs).clamp(durationMs: controller.durationMs),
                  ),
                  icon: const Icon(Icons.select_all_rounded, size: 18),
                  label: const Text('全选'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editTime(
    BuildContext context,
    String title,
    int initialMs,
    ValueChanged<int> onSave,
  ) async {
    final int? ms = await askTimeCoordinate(
      context,
      title: title,
      currentMs: initialMs,
      maxMs: controller.durationMs,
    );
    if (ms == null) return;
    onSave(ms);
  }
}

class _TimeField extends StatelessWidget {
  const _TimeField({required this.label, required this.value, required this.onTap});

  final String label;
  final String value;
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => unawaited(onTap()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(label, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 2),
            Text(
              value,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZoomButton extends StatelessWidget {
  const _ZoomButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      icon: Icon(icon, size: 20),
      onPressed: onPressed,
    );
  }
}
