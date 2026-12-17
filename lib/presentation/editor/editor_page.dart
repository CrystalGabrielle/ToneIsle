import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/project_controller.dart';
import '../../domain/audio_source.dart';
import '../../domain/trim_range.dart';
import '../../infrastructure/gesture_exclusion.dart';
import '../../utils/layout.dart';
import '../../utils/time_format.dart';
import '../export/export_sheet.dart';
import '../widgets/action_feedback.dart';
import '../widgets/position_bar.dart';
import 'widgets/edit_toolbar.dart';
import 'widgets/selection_actions.dart';
import 'widgets/transport_bar.dart';
import 'widgets/trim_summary_bar.dart';
import 'widgets/waveform_view.dart';

/// 编辑器主页面（PRD §6.1、§16）：竖屏单列、横屏时间轴与工具分栏。
class EditorPage extends StatefulWidget {
  const EditorPage({super.key, required this.controller});

  final ProjectController controller;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  @override
  Widget build(BuildContext context) {
    final ProjectController c = widget.controller;
    // 系统手势区不参与常规 SafeArea，需要从 MediaQuery 单独取；与原生排除区叠加。
    final EdgeInsets gestureInsets = MediaQuery.of(context).systemGestureInsets;
    final double inset = math.max(
      14.0,
      math.min(24.0, math.max(gestureInsets.left, gestureInsets.right)),
    );
    if (c.source == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('音屿')),
        body: const Center(child: Text('尚未打开音频')),
      );
    }
    final bool landscape = isPhoneLandscape(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              c.source!.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            Text(
              '${c.source!.codec.label} · ${formatTimecode(c.durationMs)} · ${c.source!.sampleRateLabel} · ${c.source!.channelLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '操作记录',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.history_rounded),
            onPressed: () => unawaited(
              showActionHistory(
                context,
                title: '单轨操作记录',
                history: c.actionHistory,
              ),
            ),
          ),
          IconButton(
            tooltip: '保存草稿',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.save_outlined),
            onPressed: () async {
              await c.saveDraft();
              if (!mounted) return;
              _hint('草稿已保存，下次可在最近工程继续编辑');
            },
          ),
          IconButton(
            tooltip: '撤销',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.undo_rounded),
            onPressed: c.canUndo ? c.undo : null,
          ),
          IconButton(
            tooltip: '重做',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.redo_rounded),
            onPressed: c.canRedo ? c.redo : null,
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: c,
        builder: (BuildContext context, Widget? child) {
          final List<Widget> mainColumn = _mainColumn(context, c, landscape);
          final List<Widget> sideColumn = _sideColumn(context, c);
          if (!landscape) {
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(inset, 4, inset, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[...mainColumn, ...sideColumn],
              ),
            );
          }
          // 横屏：左列专注波形与选区，右列放工具/清单，减少纵向滚动。
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                flex: 3,
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(inset, 4, 6, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: mainColumn,
                  ),
                ),
              ),
              SizedBox(
                width: math.min(
                  320.0,
                  MediaQuery.of(context).size.width * 0.36,
                ),
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(4, 4, inset, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: sideColumn,
                  ),
                ),
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
          onPressed: () => unawaited(showExportSheet(context, c)),
          icon: const Icon(Icons.ios_share_rounded),
          label: const Text('导出'),
        ),
      ),
    );
  }

  List<Widget> _mainColumn(
    BuildContext context,
    ProjectController c,
    bool landscape,
  ) {
    return <Widget>[
      ActionFeedbackBanner(
        action: c.lastAction,
        canUndo: c.canUndo,
        onUndo: c.undo,
        onDismiss: c.dismissAction,
        onHistory: () => unawaited(
          showActionHistory(context, title: '单轨操作记录', history: c.actionHistory),
        ),
        historyCount: c.actionHistory.length,
      ),
      if (c.loading)
        SizedBox(
          height: landscape ? 148 : 236,
          child: const Center(child: CircularProgressIndicator()),
        )
      else
        EdgeGestureGuard(
          child: SizedBox(
            height: landscape ? 148 : 236,
            child: WaveformView(controller: c),
          ),
        ),
      const SizedBox(height: 10),
      TrimSummaryBar(
        controller: c,
        onPreview: c.playSelection,
      ),
      const SizedBox(height: 8),
      Card(
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PositionBar(
              playheadMs: c.playheadMs,
              range: c.range,
              durationMs: c.durationMs,
              snap: c.snapEnabled,
              onSnapChanged: c.setSnapEnabled,
              onPlayheadChanged: c.setPlayhead,
              onRangeChanged: (int? start, int? end) => c.setRange(
                TrimRange(
                  startMs: start ?? c.range.startMs,
                  endMs: end ?? c.range.endMs,
                ),
              ),
              showSelectionFields: false,
              title: '试听',
              bare: true,
            ),
            const Divider(height: 1),
            TransportBar(controller: c, bare: true),
          ],
        ),
      ),
    ];
  }

  List<Widget> _sideColumn(BuildContext context, ProjectController c) {
    final ThemeData theme = Theme.of(context);
    return <Widget>[
      const SizedBox(height: 12),
      Text(
        '编辑工具',
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 8),
      EditToolbar(controller: c),
      const SizedBox(height: 10),
      EditHistoryPanel(controller: c),
      const SizedBox(height: 10),
      Text(
        '提示：波形顶部标尺带是试听条，点选或拖动即可定位（磁吸自动对齐选区与编辑片段）；'
        '拖左右滑轴框选范围；双指缩放时间轴。'
        '试听条与选区都能输入时间坐标；磁吸关闭后可自由微调。'
        '删除/静音会显示在波形与编辑清单里，可撤销或单独移除。',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ];
  }

  void _hint(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}
