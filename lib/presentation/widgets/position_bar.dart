import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../domain/trim_range.dart';
import '../../utils/time_format.dart';
import 'time_coordinate.dart';

/// 时间定位控制栏：试听条、选区坐标和磁吸开关。
class PositionBar extends StatelessWidget {
  const PositionBar({
    super.key,
    required this.playheadMs,
    required this.range,
    required this.durationMs,
    required this.snap,
    required this.onSnapChanged,
    required this.onPlayheadChanged,
    required this.onRangeChanged,
    this.onPreviewPlayhead,
    this.onPreviewSelection,
    this.showSelectionFields = true,
    this.showSnap = true,
    this.title = '时间定位',
    this.bare = false,
  });

  final int playheadMs;
  final TrimRange range;
  final int durationMs;
  final bool snap;
  final ValueChanged<bool> onSnapChanged;
  final ValueChanged<int> onPlayheadChanged;
  /// start / end 为 null 时表示该侧不变。
  final void Function(int? start, int? end) onRangeChanged;
  /// 从试听条当前位置开始播放。
  final VoidCallback? onPreviewPlayhead;
  final VoidCallback? onPreviewSelection;
  final bool showSelectionFields;
  /// 为 false 时不画磁吸开关，由外层和缩放条放在同一行。
  final bool showSnap;
  final String title;

  /// 为 true 时不包卡片，方便和播放控制合成同一个区域。
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final int limit = math.max(durationMs, 1000);
    final Widget body = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              '$title · ${snap ? '磁吸已开启，自动对齐音频段与选区' : '磁吸已关闭，可自由调整位置'}',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            Row(
              children: <Widget>[
                if (showSelectionFields)
                  Expanded(child: _playheadField(context, scheme, limit))
                else
                  _playheadField(context, scheme, limit),
                if (showSelectionFields)
                  Expanded(
                    child: TimeCoordinateField(
                      label: '选区起点',
                      value: formatTimecode(range.startMs),
                      onTap: () async {
                        final int? ms = await askTimeCoordinate(
                          context,
                          title: '设置选区起点',
                          currentMs: range.startMs,
                          maxMs: limit,
                        );
                        if (ms != null) onRangeChanged(ms, null);
                      },
                    ),
                  ),
                if (showSelectionFields)
                  Expanded(
                    child: TimeCoordinateField(
                      label: '选区终点',
                      value: formatTimecode(range.endMs),
                      onTap: () async {
                        final int? ms = await askTimeCoordinate(
                          context,
                          title: '设置选区终点',
                          currentMs: range.endMs,
                          maxMs: limit,
                        );
                        if (ms != null) onRangeChanged(null, ms);
                      },
                    ),
                  ),
                if (showSnap) ...<Widget>[
                  if (!showSelectionFields) const Spacer(),
                  FilterChip(
                    label: Text(snap ? '磁吸 开' : '磁吸 关'),
                    selected: snap,
                    showCheckmark: false,
                    avatar: Icon(
                      snap ? Icons.grid_on_rounded : Icons.grid_off_rounded,
                      size: 15,
                    ),
                    tooltip: snap
                        ? '磁吸开启：试听条、选区与片段边界自动对齐'
                        : '磁吸关闭：所有位置可自由调整',
                    visualDensity: VisualDensity.compact,
                    onSelected: onSnapChanged,
                  ),
                ],
              ],
            ),
            if (onPreviewPlayhead != null || onPreviewSelection != null)
              Row(
                children: <Widget>[
                  if (onPreviewPlayhead != null)
                    Expanded(
                      child: TextButton.icon(
                        onPressed: onPreviewPlayhead,
                        icon: const Icon(Icons.play_arrow_rounded, size: 18),
                        label: const Text('试听试听条'),
                      ),
                    ),
                  if (onPreviewSelection != null)
                    Expanded(
                      child: TextButton.icon(
                        onPressed: onPreviewSelection,
                        icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                        label: const Text('试听选区'),
                      ),
                    ),
                ],
              ),
          ],
        ),
      );
    if (bare) return body;
    return Card(margin: EdgeInsets.zero, child: body);
  }

  Widget _playheadField(BuildContext context, ColorScheme scheme, int limit) {
    return TimeCoordinateField(
      label: '试听条',
      value: formatTimecode(playheadMs),
      color: scheme.tertiary,
      icon: Icons.play_arrow_rounded,
      onTap: () async {
        final int? ms = await askTimeCoordinate(
          context,
          title: '设置试听条位置',
          currentMs: playheadMs,
          maxMs: limit,
        );
        if (ms != null) onPlayheadChanged(ms);
      },
    );
  }
}
