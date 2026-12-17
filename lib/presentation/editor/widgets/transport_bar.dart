import 'package:flutter/material.dart';

import '../../../application/project_controller.dart';
import '../../../utils/time_format.dart';

/// 播放控制条（PRD §5.5）。
class TransportBar extends StatelessWidget {
  const TransportBar({super.key, required this.controller, this.bare = false});

  final ProjectController controller;

  /// 为 true 时不包卡片，方便和试听定位合成同一个区域。
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Widget row = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: <Widget>[
            IconButton(
              tooltip: '后退 5 秒',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.replay_5_rounded, size: 22),
              onPressed: () => controller.setPlayhead(controller.playheadMs - 5000),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: const EdgeInsets.all(10),
                minimumSize: const Size(44, 44),
              ),
              onPressed: controller.togglePlay,
              child: Icon(controller.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 24),
            ),
            IconButton(
              tooltip: '前进 5 秒',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.forward_5_rounded, size: 22),
              onPressed: () => controller.setPlayhead(controller.playheadMs + 5000),
            ),
            const SizedBox(width: 4),
            // 窄屏时时间码可省略，避免 Row 溢出（真机 1200x2670 @520dpi 实测溢出 24px）。
            Flexible(
              child: Text(
                formatTimecode(controller.playheadMs),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ),
            PopupMenuButton<double>(
              tooltip: '播放速度',
              initialValue: controller.rate,
              onSelected: controller.setRate,
              itemBuilder: (BuildContext ctx) => <PopupMenuEntry<double>>[
                const PopupMenuItem<double>(value: 1, child: Text('1.0× 正常')),
                const PopupMenuItem<double>(value: 1.5, child: Text('1.5×')),
                const PopupMenuItem<double>(value: 2, child: Text('2.0×')),
                const PopupMenuItem<double>(value: 0.5, child: Text('0.5×')),
              ],
              child: Chip(
                label: Text('${controller.rate}×'),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                labelPadding: EdgeInsets.zero,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
            IconButton(
              tooltip: 'A-B 选区循环',
              visualDensity: VisualDensity.compact,
              isSelected: controller.abLoop,
              icon: const Icon(Icons.repeat_rounded),
              onPressed: controller.toggleAbLoop,
            ),
          ],
        ),
      );
    if (bare) return row;
    return Card(child: row);
  }
}
