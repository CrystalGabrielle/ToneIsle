import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/mix_controller.dart';
import '../../application/project_controller.dart';
import '../../domain/action_record.dart';
import '../../domain/mix_clip.dart';
import '../../domain/mix_project.dart';
import '../../domain/mix_track.dart';
import '../widgets/action_feedback.dart';
import '../widgets/position_bar.dart';
import '../../infrastructure/file_service.dart';
import '../../infrastructure/recorder_service.dart';
import '../../infrastructure/gesture_exclusion.dart';
import '../../utils/time_format.dart';
import '../widgets/brand_logo.dart';
import 'mix_export_sheet.dart';
import 'mix_timeline.dart';

/// 多轨合成编辑页（PRD §14、§14.6）：Audition 式并排多轨，
/// 每轨独立拖拽与剪辑片段，最后混音输出为一个文件。
class MixPage extends StatefulWidget {
  const MixPage({
    super.key,
    required this.controller,
    this.mixController,
    this.initialUri,
  });

  final ProjectController controller;

  /// 从首页草稿、录音或分享打开时，清空后把这个音频加为第一条音轨。
  final String? initialUri;

  /// 仅供注入测试替身；生产路径自行创建并恢复草稿。
  final MixController? mixController;

  @override
  State<MixPage> createState() => _MixPageState();
}

class _MixPageState extends State<MixPage> {
  late final MixController _mix;

  @override
  void initState() {
    super.initState();
    _mix =
        widget.mixController ?? MixController(engine: widget.controller.engine);
    if (widget.mixController == null) unawaited(_boot());
  }

  Future<void> _boot() async {
    await _mix.startFresh();
    final String? uri = widget.initialUri;
    if (uri == null || uri.isEmpty || !mounted) return;
    final String? error = await _mix.addFromUri(uri);
    if (error != null && mounted) _snack(error);
  }

  @override
  void dispose() {
    if (widget.mixController == null) _mix.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final EdgeInsets gestureInsets = MediaQuery.of(context).systemGestureInsets;
    final double inset = math.max(
      10.0,
      math.min(22.0, math.max(gestureInsets.left, gestureInsets.right)),
    );
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '多轨合成',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            AnimatedBuilder(
              animation: _mix,
              builder: (BuildContext context, Widget? child) => Text(
                '${_mix.tracks.length} / ${MixProject.maxTracks} 条音轨 · ${_mix.clipCount} 片段'
                ' · 总时长 ${formatTimecode(_mix.outputDurationMs)}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          AnimatedBuilder(
            animation: _mix,
            builder: (BuildContext context, Widget? child) => Row(
              children: <Widget>[
                IconButton(
                  tooltip: '撤销',
                  icon: const Icon(Icons.undo_rounded),
                  onPressed: _mix.canUndo ? _mix.undo : null,
                ),
                IconButton(
                  tooltip: '重做',
                  icon: const Icon(Icons.redo_rounded),
                  onPressed: _mix.canRedo ? _mix.redo : null,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '操作记录',
            icon: const Icon(Icons.history_rounded),
            onPressed: () => unawaited(
              showActionHistory(
                context,
                title: '多轨操作记录',
                history: _mix.actionHistory,
              ),
            ),
          ),
          IconButton(
            tooltip: '清空所有音轨',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () => unawaited(_confirmClear()),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: _mix,
        builder: (BuildContext context, Widget? child) {
          if (_mix.loading) {
            return const Center(child: CircularProgressIndicator());
          }
          final List<Widget> top = <Widget>[
            _TopBar(
              controller: _mix,
              onAdd: () => unawaited(_addTrack()),
              onRecord: () => unawaited(_recordTrack()),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
              child: _positionBar(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
              child: ActionFeedbackBanner(
                action: _mix.lastAction,
                canUndo: _mix.canUndo,
                onUndo: _mix.undo,
                onDismiss: _mix.clearMessage,
                onHistory: () => unawaited(
                  showActionHistory(
                    context,
                    title: '多轨操作记录',
                    history: _mix.actionHistory,
                  ),
                ),
                historyCount: _mix.actionHistory.length,
              ),
            ),
          ];
          final Widget timelineBody = _mix.tracks.isEmpty
              ? _EmptyState(
                  onAdd: () => unawaited(_addTrack()),
                  onRecord: () => unawaited(_recordTrack()),
                )
              : Card(
                  clipBehavior: Clip.antiAlias,
                  margin: EdgeInsets.fromLTRB(inset, 2, inset, 6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: EdgeGestureGuard(
                    bandHeight: math.min(
                      GestureExclusion.maxBandHeight,
                      mixTimelineContentHeight(_mix.tracks.length),
                    ),
                    bandAlignment: Alignment.topCenter,
                    child: SizedBox(
                      height: mixTimelineContentHeight(_mix.tracks.length),
                      child: MixTimeline(controller: _mix),
                    ),
                  ),
                );
          final List<Widget> tools = <Widget>[
            _EditToolbar(
              controller: _mix,
              onParameter: _askParameter,
            ),
            _ClipInspector(controller: _mix, onParameter: _askParameter),
          ];
          // 顶栏、时间轴、工具和属性在同一条纵向滚动里。时间轴按轨道数展开，
          // 不再和上下区域抢高度。
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                ...top,
                timelineBody,
                ...tools,
              ],
            ),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: AnimatedBuilder(
                animation: _mix,
                builder: (BuildContext context, Widget? child) =>
                    _exportActions(context),
              ),
            ),
    );
  }

  /// 选区与试听条的坐标控制栏：竖屏在时间轴上方，横屏在右侧工具栏。
  Widget _positionBar() => PositionBar(
        playheadMs: _mix.playheadMs,
        range: _mix.selection,
        durationMs: _mix.outputDurationMs,
        snap: _mix.snap,
        onSnapChanged: _mix.setSnap,
        onPlayheadChanged: _mix.setPlayhead,
        onRangeChanged: (int? start, int? end) => _mix.setSelection(
          start ?? _mix.selection.startMs,
          end ?? _mix.selection.endMs,
        ),
        onPreviewPlayhead: () => unawaited(_mix.togglePreview()),
        onPreviewSelection: () => unawaited(_mix.previewSelection()),
        showSnap: false,
        title: '选区 / 试听条定位',
      );

  /// 底部（竖屏）或右侧栏（横屏）的试听 / 合成导出按钮。
  Widget _exportActions(BuildContext context, {bool vertical = false}) {
    final Widget preview = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 13)),
      onPressed: _mix.busy || !_mix.canExport
          ? null
          : () => unawaited(_mix.togglePreview()),
      icon: Icon(_mix.previewing
          ? Icons.stop_rounded
          : Icons.play_arrow_rounded),
      label: Text(_mix.previewing ? '停止试听' : '试听混音'),
    );
    final Widget export = FilledButton.icon(
      style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 13)),
      onPressed: _mix.canExport
          ? () => unawaited(showMixExportSheet(
              context,
              _mix,
              defaultFormat: widget.controller.settings.defaultFormat,
              defaultBitrate: widget.controller.settings.defaultBitrate,
            ))
          : null,
      icon: const Icon(Icons.merge_type_rounded),
      label: const Text('合成导出'),
    );
    if (vertical) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[preview, const SizedBox(height: 8), export],
      );
    }
    return Row(
      children: <Widget>[
        Expanded(child: preview),
        const SizedBox(width: 10),
        Expanded(flex: 2, child: export),
      ],
    );
  }

  Future<void> _recordTrack() async {
    final bool hasRecordTrack =
        _mix.tracks.any((MixTrack t) => t.id == MixController.recordTrackId);
    if (!hasRecordTrack && _mix.tracks.length >= MixProject.maxTracks) {
      _snack('最多支持 ${MixProject.maxTracks} 条音轨');
      return;
    }
    final int at = _mix.playheadMs;
    final String? path = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext ctx) => const _MixRecorderSheet(),
    );
    if (path == null || path.isEmpty || !mounted) return;
    final String? error = await _mix.recordOntoFixedTrack(path, offsetMs: at);
    if (error != null && mounted) _snack(error);
  }

  Future<void> _addTrack() async {
    try {
      final List<PickedFile> picked = await _mix.fileService.pickAudioFiles();
      for (final PickedFile file in picked) {
        final String? error = await _mix.addFromUri(file.uri);
        if (error != null && mounted) _snack(error);
      }
    } on Object catch (error) {
      if (mounted) _snack('导入失败：$error');
    }
  }

  /// 增益 / 淡入淡出参数对话框，返回值应用到当前音轨的全部音频块。
  Future<void> _askParameter(_ParameterKind kind) async {
    final double? value = await showDialog<double>(
      context: context,
      builder: (BuildContext ctx) => _ParameterDialog(kind: kind),
    );
    if (value == null) {
      _mix.noteAction(ActionKind.cancel, '已取消参数设置', detail: '未做任何修改');
      return;
    }
    final MixController c = _mix;
    switch (kind) {
      case _ParameterKind.gain:
        c.gainSelection(value);
      case _ParameterKind.fadeIn:
        c.fadeSelectionIn((value * 1000).round());
      case _ParameterKind.fadeOut:
        c.fadeSelectionOut((value * 1000).round());
    }
  }

  Future<void> _confirmClear() async {
    if (_mix.tracks.isEmpty) return;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.delete_sweep_outlined),
        title: const Text('清空所有音轨？'),
        content: const Text('会移除当前多轨工程与草稿，原始音频文件不会被删除。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _mix.clearAll();
    } else {
      _mix.noteAction(ActionKind.cancel, '已取消清空音轨', detail: '所有音轨保持不变');
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

enum _ParameterKind { gain, fadeIn, fadeOut }

/// 顶部：添加音轨、录音、选区读数、缩放滑杆。
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.controller,
    required this.onAdd,
    required this.onRecord,
  });

  final MixController controller;
  final VoidCallback onAdd;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              FilledButton.tonalIcon(
                onPressed:
                    controller.busy ||
                        controller.tracks.length >= MixProject.maxTracks
                    ? null
                    : onAdd,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('添加音轨'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed:
                    controller.busy ||
                        controller.tracks.length >= MixProject.maxTracks
                    ? null
                    : onRecord,
                icon: const Icon(Icons.mic_none_rounded, size: 18),
                label: const Text('录音'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ExcludeSemantics(
                  child: Text(
                    controller.hasSelection
                        ? '选区 ${formatTimecode(controller.selection.startMs)} → '
                              '${formatTimecode(controller.selection.endMs)}'
                        : '拖空白处建立选区 · 拖片段移动 · 双指缩放',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Row(
            children: <Widget>[
              _MiniAction(
                icon: Icons.zoom_out_rounded,
                tooltip: '缩小时间轴',
                onPressed: () => _zoomBy(1 / 1.5),
              ),
              SizedBox(
                width: 46,
                child: Text(
                  _zoomLabel(controller.zoom),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              Expanded(child: _zoomSlider(context)),
              _MiniAction(
                icon: Icons.zoom_in_rounded,
                tooltip: '放大时间轴',
                onPressed: () => _zoomBy(1.5),
              ),
              FilterChip(
                label: Text(controller.snap ? '磁吸 开' : '磁吸 关'),
                selected: controller.snap,
                showCheckmark: false,
                avatar: Icon(
                  controller.snap ? Icons.grid_on_rounded : Icons.grid_off_rounded,
                  size: 15,
                ),
                tooltip: controller.snap ? '磁吸已开启' : '磁吸已关闭',
                visualDensity: VisualDensity.compact,
                onSelected: controller.setSnap,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _zoomSlider(BuildContext context) => SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 2,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
        ),
        child: Slider(
          value: _zoomSliderValue(controller.zoom),
          onChanged: (double v) => controller.setZoom(_zoomFromSlider(v)),
        ),
      );

  void _zoomBy(double factor) {
    controller.setZoom(controller.zoom * factor);
    controller.focusOn(
      controller.viewportAnchorMs + (controller.viewportMs / 2).round(),
      announce: false,
    );
  }

}

/// 缩放滑杆用对数刻度：低倍率看全曲、高倍率做帧级定位同样好调。
const double _minZoom = 0.02;
const double _maxZoom = 16;

double _zoomSliderValue(double zoom) =>
    (math.log(zoom.clamp(_minZoom, _maxZoom)) - math.log(_minZoom)) /
    (math.log(_maxZoom) - math.log(_minZoom));

double _zoomFromSlider(double value) => math.exp(
    math.log(_minZoom) +
        value.clamp(0.0, 1.0) * (math.log(_maxZoom) - math.log(_minZoom)));

String _zoomLabel(double zoom) => zoom < 0.1
    ? '${zoom.toStringAsFixed(3)}×'
    : '${zoom.toStringAsFixed(1)}×';

/// 顶栏紧凑图标按钮：固定 28dp 命中区，tooltip 同时作为无障碍标签。
class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 18),
      iconSize: 18,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
    );
  }
}

/// 编辑工具条：切割按当前音轨的选区切开，其余按钮只改点选的那一个音频块。
class _EditToolbar extends StatelessWidget {
  const _EditToolbar({
    required this.controller,
    required this.onParameter,
  });

  final MixController controller;
  final Future<void> Function(_ParameterKind kind) onParameter;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final List<Widget> tools = <Widget>[
            _Tool(
              Icons.content_cut_rounded,
              '切割',
              () => controller.cutSelection(),
              enabled: controller.hasExplicitTrack && controller.hasSelection,
            ),
            _Tool(
              Icons.delete_outline_rounded,
              '删除音频块',
              () => controller.deleteSelection(),
              enabled: controller.selectedClip != null,
            ),
            _Tool(
              Icons.volume_off_outlined,
              '静音音频块',
              () => controller.muteSelection(),
              enabled: controller.selectedClip != null,
            ),
            _Tool(
              Icons.tune_rounded,
              '增益',
              () => onParameter(_ParameterKind.gain),
              enabled: controller.selectedClip != null,
            ),
            _Tool(
              Icons.north_east_rounded,
              '淡入',
              () => onParameter(_ParameterKind.fadeIn),
              enabled: controller.selectedClip != null,
            ),
            _Tool(
              Icons.south_east_rounded,
              '淡出',
              () => onParameter(_ParameterKind.fadeOut),
              enabled: controller.selectedClip != null,
            ),
            _Tool(
              Icons.control_point_duplicate_rounded,
              '复制音频块',
              () => controller.duplicateClip(),
              enabled: controller.selectedClip != null,
            ),
            _Tool(
              Icons.select_all_rounded,
              '全选',
              () => controller.selectAll(),
              enabled: controller.hasExplicitTrack,
            ),
      _Tool(
        Icons.deselect_rounded,
        '清除选区',
        () => controller.clearSelection(),
        enabled: controller.hasSelection,
      ),
    ];
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Wrap(spacing: 0, runSpacing: 2, children: tools),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool(this.icon, this.label, this.onPressed, {this.enabled = true});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color color = enabled
        ? scheme.primary
        : scheme.onSurfaceVariant.withValues(alpha: 0.4);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: enabled ? onPressed : null,
        child: Semantics(
          button: true,
          enabled: enabled,
          label: label,
          child: SizedBox(
            width: 62,
            height: 54,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 20, color: color),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 选中片段属性面板：源内片段双滑轴、时间轴位置、增益、静音、淡入淡出、删除。
class _ClipInspector extends StatelessWidget {
  const _ClipInspector({required this.controller, required this.onParameter});

  final MixController controller;
  final Future<void> Function(_ParameterKind kind) onParameter;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final MixClip? clip = controller.selectedClip;
    final MixTrack? track = controller.selectedTrack;
    if (clip == null || track == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(
          '标尺顶部青色把手是试听条，蓝色把手调整选区边界；轨道空白处拖动可新建选区。'
          '试听混音从试听条开始，「试听选区」从选区起点开始；磁吸可关闭后自由定位。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final int duration = track.source.durationMs;
    final int offsetMax = math
        .max(60000, controller.outputDurationMs + 30000)
        .toInt();
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.audiotrack_rounded, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '选中片段 · ${track.source.displayName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '${formatTimecode(clip.lengthMs)} @ ${formatTimecode(clip.offsetMs)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              IconButton(
                tooltip: '静音片段',
                icon: Icon(
                  clip.muted
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  size: 18,
                ),
                color: clip.muted ? scheme.error : scheme.onSurfaceVariant,
                onPressed: () => controller.updateClip(
                  track.id,
                  clip.id,
                  muted: !clip.muted,
                ),
              ),
              IconButton(
                tooltip: '删除片段',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => controller.removeClip(track.id, clip.id),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '源内片段',
              style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${formatTimecode(clip.sourceStartMs)} → ${formatTimecode(clip.sourceEndMs)}',
              style: theme.textTheme.labelMedium?.copyWith(
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: RangeSlider(
            values: RangeValues(
              clip.sourceStartMs.toDouble().clamp(0, duration.toDouble()),
              clip.sourceEndMs.toDouble().clamp(0, duration.toDouble()),
            ),
            min: 0,
            max: math.max(duration.toDouble(), 1),
            onChanged: (RangeValues v) => controller.updateClip(
              track.id,
              clip.id,
              sourceStartMs: v.start.round(),
              sourceEndMs: v.end.round(),
            ),
            onChangeStart: (RangeValues v) => controller.beginGesture(),
            onChangeEnd: (RangeValues v) => controller.endGesture(),
            ),
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _LabelRow(
                      label: '起始位置',
                      value: formatTimecode(clip.offsetMs),
                    ),
                    Slider(
                      value: clip.offsetMs.toDouble().clamp(
                        0,
                        offsetMax.toDouble(),
                      ),
                      min: 0,
                      max: offsetMax.toDouble(),
                      onChanged: (double v) => controller.updateClip(
                        track.id,
                        clip.id,
                        offsetMs: v.round(),
                      ),
                      onChangeStart: (double v) => controller.beginGesture(),
                      onChangeEnd: (double v) => controller.endGesture(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _LabelRow(
                      label: '片段音量',
                      value:
                          '${clip.gainDb >= 0 ? '+' : ''}${clip.gainDb.toStringAsFixed(1)} dB',
                    ),
                    Slider(
                      value: clip.gainDb.clamp(-24, 12).toDouble(),
                      min: -24,
                      max: 12,
                      divisions: 36,
                      onChanged: (double v) =>
                          controller.updateClip(track.id, clip.id, gainDb: v),
                      onChangeStart: (double v) => controller.beginGesture(),
                      onChangeEnd: (double v) => controller.endGesture(),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Row(
            children: <Widget>[
              TextButton.icon(
                onPressed: () => onParameter(_ParameterKind.fadeIn),
                icon: const Icon(Icons.north_east_rounded, size: 14),
                label: Text('淡入 ${(clip.fadeInMs / 1000).toStringAsFixed(2)}s'),
              ),
              TextButton.icon(
                onPressed: () => onParameter(_ParameterKind.fadeOut),
                icon: const Icon(Icons.south_east_rounded, size: 14),
                label: Text(
                  '淡出 ${(clip.fadeOutMs / 1000).toStringAsFixed(2)}s',
                ),
              ),
              const Spacer(),
              Text(
                '轨级 ${track.gainDb.toStringAsFixed(0)} dB',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LabelRow extends StatelessWidget {
  const _LabelRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const Spacer(),
        Text(
          value,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd, required this.onRecord});

  final VoidCallback onAdd;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const BrandLogo(size: 56),
            const SizedBox(height: 8),
            Text('还没有音轨', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              '可以导入已有音频，也可以直接录一条新音轨。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded),
              label: const Text('添加第一条音轨'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onRecord,
              icon: const Icon(Icons.mic_none_rounded),
              label: const Text('录一条音轨'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 参数对话框自持 controller，避免退出动画期间被提前 dispose 导致红屏。
class _ParameterDialog extends StatefulWidget {
  const _ParameterDialog({required this.kind});

  final _ParameterKind kind;

  @override
  State<_ParameterDialog> createState() => _ParameterDialogState();
}

class _ParameterDialogState extends State<_ParameterDialog> {
  late final TextEditingController _field;

  @override
  void initState() {
    super.initState();
    _field = TextEditingController(
      text: widget.kind == _ParameterKind.gain ? '3' : '0.50',
    );
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String title = switch (widget.kind) {
      _ParameterKind.gain => '音量增益 (dB)',
      _ParameterKind.fadeIn => '淡入时长 (秒)',
      _ParameterKind.fadeOut => '淡出时长 (秒)',
    };
    return AlertDialog(
      title: Text(title),
      content: TextField(
        controller: _field,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        autofocus: true,
        decoration: InputDecoration(
          hintText: widget.kind == _ParameterKind.gain
              ? '-24 ~ 12'
              : '0.10 ~ 10.00',
          border: const OutlineInputBorder(),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final double? v = double.tryParse(_field.text.trim());
            if (v == null) {
              Navigator.of(context).pop();
              return;
            }
            final double value = widget.kind == _ParameterKind.gain
                ? v.clamp(-24, 24).toDouble()
                : v.clamp(0.1, 10).toDouble();
            Navigator.of(context).pop(value);
          },
          child: const Text('应用'),
        ),
      ],
    );
  }
}

enum _RecPhase { idle, recording, paused }

/// 在多轨页里录一条新音轨。停止后把文件交给调用方加入时间轴。
class _MixRecorderSheet extends StatefulWidget {
  const _MixRecorderSheet();

  @override
  State<_MixRecorderSheet> createState() => _MixRecorderSheetState();
}

class _MixRecorderSheetState extends State<_MixRecorderSheet> {
  final RecorderService _recorder = const RecorderService();
  _RecPhase _phase = _RecPhase.idle;
  Timer? _ticker;
  int _elapsedMs = 0;
  double _level = 0;

  @override
  void dispose() {
    _ticker?.cancel();
    if (_phase != _RecPhase.idle) unawaited(_recorder.discard());
    super.dispose();
  }

  void _hint(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _watch() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 120), (Timer _) async {
      if (!mounted || _phase == _RecPhase.idle) return;
      try {
        final int elapsed = await _recorder.elapsedMs();
        final double level = await _recorder.amplitude();
        if (!mounted) return;
        setState(() {
          _elapsedMs = elapsed;
          _level = level;
        });
      } on Object {
        // 单次采样失败不影响录音。
      }
    });
  }

  Future<void> _start() async {
    try {
      final RecordingFile? file = await _recorder.start();
      if (!mounted) return;
      if (file == null) {
        _hint('录音启动失败，请重试');
        return;
      }
      setState(() {
        _phase = _RecPhase.recording;
        _elapsedMs = 0;
        _level = 0;
      });
      _watch();
    } on PlatformException catch (error) {
      if (!mounted) return;
      _hint(error.code == 'E_PERMISSION_DENIED'
          ? '需要麦克风权限才能录音，请在系统设置中允许后重试'
          : '录音启动失败：${error.message ?? error.code}');
    } on Object {
      if (mounted) _hint('录音启动失败，请重试');
    }
  }

  Future<void> _pause() async {
    final bool ok = await _recorder.pause();
    if (!mounted) return;
    if (ok) {
      setState(() => _phase = _RecPhase.paused);
    } else {
      _hint('当前设备不支持暂停，可直接停止');
    }
  }

  Future<void> _resume() async {
    final bool ok = await _recorder.resume();
    if (!mounted) return;
    if (ok) setState(() => _phase = _RecPhase.recording);
  }

  Future<void> _stop() async {
    _ticker?.cancel();
    final RecordingFile? saved = await _recorder.stop();
    if (!mounted) return;
    setState(() => _phase = _RecPhase.idle);
    if (saved == null || saved.path.isEmpty) {
      _hint('录音过短或保存失败，请重试');
      return;
    }
    Navigator.of(context).pop(saved.path);
  }

  Future<void> _discard() async {
    _ticker?.cancel();
    await _recorder.discard();
    if (!mounted) return;
    setState(() => _phase = _RecPhase.idle);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool active = _phase != _RecPhase.idle;
    return PopScope(
      canPop: !active,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop && active) unawaited(_discard());
      },
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text('录一条新音轨', style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                active
                    ? (_phase == _RecPhase.paused ? '已暂停' : '正在录音')
                    : '从试听条当前位置开始，追加到固定的录音轨',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: Text(
                  formatTimecode(_elapsedMs),
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: active ? _level.clamp(0.02, 1).toDouble() : 0,
                    minHeight: 10,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (!active)
                FilledButton.icon(
                  onPressed: () => unawaited(_start()),
                  icon: const Icon(Icons.fiber_manual_record_rounded),
                  label: const Text('开始录音'),
                )
              else
                Wrap(
                  spacing: 8,
                  alignment: WrapAlignment.center,
                  children: <Widget>[
                    if (_phase == _RecPhase.recording)
                      OutlinedButton.icon(
                        onPressed: () => unawaited(_pause()),
                        icon: const Icon(Icons.pause_rounded),
                        label: const Text('暂停'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: () => unawaited(_resume()),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('继续'),
                      ),
                    FilledButton.icon(
                      onPressed: () => unawaited(_stop()),
                      icon: const Icon(Icons.stop_rounded),
                      label: const Text('停止并加入'),
                    ),
                    TextButton(
                      onPressed: () => unawaited(_discard()),
                      child: const Text('放弃'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
