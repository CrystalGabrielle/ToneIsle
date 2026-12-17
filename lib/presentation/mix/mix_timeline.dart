import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/mix_controller.dart';
import '../../domain/mix_clip.dart';
import '../../domain/mix_track.dart';
import '../../domain/trim_range.dart';
import '../../utils/time_format.dart';

/// 轨道配色（轨头、片段、时间轴条带共用）。
Color mixTrackColor(ColorScheme scheme, int index) => switch (index % 5) {
  0 => scheme.primary,
  1 => scheme.tertiary,
  2 => scheme.secondary,
  3 => scheme.error,
  _ => scheme.onSurfaceVariant,
};

/// 每秒像素数：zoom=1 时 20px/s；最低 0.02× 纵览长音频，16× 精细定位。
double pxPerMsOf(double zoom) => 0.02 * zoom;

/// 时间轴内容高度（标尺 + 轨道行 + 平移滑杆），供边缘手势排除区对齐真实内容（PRD §15.1）。
double mixTimelineContentHeight(int trackCount) =>
    _rulerHeight + math.max(_laneHeight, trackCount * _laneHeight) + _panHeight;

const double _rulerHeight = 36;
const double _laneHeight = 92;
const double _panHeight = 40;
const double _headerWidth = 112;
const double _edgeGrip = 14;
const double _handleGrip = 32;

enum _DragMode {
  none,
  move,
  trimLeft,
  trimRight,
  select,
  playhead,
  selectStart,
  selectEnd,
}

/// Audition 式并排多轨时间轴（PRD §14.6、§17.3）。
///
/// 左侧是固定轨头列（名称 / 静音 / 独奏 / 音量 / 删除），右侧是共享的水平时间轴：
/// 各轨一行，行内可以有多个并排片段。支持：
/// - 拖动片段整体移动、拖动左右边缘裁剪（源内区间 + 时间轴位置同步）；
/// - 在轨道空白处横向拖动建立时间选区；标尺带上另有独立的选区起点/终点把手；
/// - 标尺带顶部的试听条（播放头）独立拖动、磁吸，与选区互不联动；
/// - 水平滚动、缩放（外部滑杆）、播放头与选区跨轨高亮。
class MixTimeline extends StatefulWidget {
  const MixTimeline({super.key, required this.controller, this.height});

  final MixController controller;

  /// 为 null 时撑满父级给到的高度。不要传 infinity，否则在剩余空间很小时会把轨道挤没。
  final double? height;

  @override
  State<MixTimeline> createState() => _MixTimelineState();
}

class _MixTimelineState extends State<MixTimeline> {
  final ScrollController _horizontal = ScrollController();
  _DragMode _mode = _DragMode.none;
  String _trackId = '';
  MixClip? _startClip;
  double _startX = 0;
  int _anchorMs = 0;
  double _pxPerMs = 0.02;
  double _scrollFraction = 0;
  double _viewportWidth = 1;
  int _lastFocusSeq = -1;
  final Map<int, Offset> _pointers = <int, Offset>{};
  double _pinchStartDistance = 1;
  double _pinchStartZoom = 1;
  int _pinchAnchorMs = 0;
  /// 当前高亮的把手：0 试听条 / 1 选区起点 / 2 选区终点；-1 为无。
  int _activeHandle = -1;
  /// 拖动选区单侧把手时，另一侧保持不动的时间。
  int _selectionAnchorMs = 0;

  MixController get _c => widget.controller;

  @override
  void dispose() {
    _horizontal.dispose();
    super.dispose();
  }

  double get _totalMs => math.max(_c.outputDurationMs + 4000, 12000).toDouble();

  int _msOf(double x) => (x / _pxPerMs).round().clamp(0, _totalMs.toInt());

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    _pxPerMs = pxPerMsOf(_c.zoom);

    return Listener(
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: AnimatedBuilder(
        animation: _c,
        builder: (BuildContext context, Widget? child) {
          _pxPerMs = pxPerMsOf(_c.zoom);
          final List<MixTrack> current = _c.tracks;
          final double width = _totalMs * _pxPerMs;
          // 时间轴纯绘制，不生成无障碍节点；避免拖拽时语义事件风暴影响 uiautomator。
          final Widget timeline = LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  // 轨道行保持完整高度，多出来的部分交给外层整页滚动，
                  // 不再按剩余空间把中间时间轴压扁。
                  const double laneHeight = _laneHeight;
                  final double contentHeight =
                      _rulerHeight + current.length * laneHeight;
                  final double viewport = math.max(
                    1.0,
                    constraints.maxWidth - _headerWidth,
                  );
                  _viewportWidth = viewport;
                  final double maxExtent = math.max(0.0, width - viewport);
                  _c.setViewportMs(viewport / _pxPerMs);
                  // 定位请求（缩放按钮 / 播放头 / 选区）只消费一次；其余时候按
                  // 视窗左端时间做锚点，保证缩放后仍停留在原来的时间位置。
                  final bool focusPending = _c.focusSeq != _lastFocusSeq;
                  if (focusPending) _lastFocusSeq = _c.focusSeq;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!_horizontal.hasClients) return;
                    final double target = focusPending
                        ? (_c.focusMs * _pxPerMs - viewport / 2)
                              .clamp(0.0, maxExtent)
                              .toDouble()
                        : (_c.viewportAnchorMs * _pxPerMs)
                              .clamp(0.0, maxExtent)
                              .toDouble();
                    _scrollFraction = maxExtent > 0 ? target / maxExtent : 0;
                    _horizontal.jumpTo(target);
                    _c.setViewportAnchor((target / _pxPerMs).round());
                  });
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      SizedBox(
                        height: contentHeight,
                        child: ExcludeSemantics(
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                SizedBox(
                                  width: _headerWidth,
                                  height: contentHeight,
                                  child: Column(
                                    children: <Widget>[
                                      SizedBox(
                                        height: _rulerHeight,
                                        child: Container(
                                          color: scheme.surfaceContainerHighest,
                                          alignment: Alignment.center,
                                          child: Text(
                                            '音轨',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                      ),
                                      ...current.asMap().entries.map(
                                        (MapEntry<int, MixTrack> e) =>
                                            _TrackHeader(
                                              controller: _c,
                                              track: e.value,
                                              index: e.key,
                                              color: mixTrackColor(
                                                scheme,
                                                e.key,
                                              ),
                                              height: laneHeight,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: SingleChildScrollView(
                                    controller: _horizontal,
                                    // 用户横向拖拽要交给片段/选区手势；平移由下方滑杆程序化完成。
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    scrollDirection: Axis.horizontal,
                                    child: SizedBox(
                                      width: width,
                                      height: contentHeight,
                                      child: Stack(
                                        children: <Widget>[
                                          Positioned(
                                            left: 0,
                                            top: 0,
                                            child: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              // 用 onTapUp 而非 onTapDown：拖动把手时
                                              // tap 竞技场会让出，不会误移播放头。
                                              onTapUp: (TapUpDetails d) {
                                                final double x =
                                                    d.localPosition.dx;
                                                if (_nearSelectionHandle(x) !=
                                                    0) {
                                                  return;
                                                }
                                                _c.movePlayhead(_msOf(x));
                                              },
                                              onHorizontalDragStart:
                                                  (DragStartDetails d) =>
                                                      _onRulerDragStart(d),
                                              onHorizontalDragUpdate:
                                                  (DragUpdateDetails d) =>
                                                      _onRulerDragUpdate(d),
                                              onHorizontalDragEnd:
                                                  (DragEndDetails d) =>
                                                      _onRulerDragEnd(),
                                              onHorizontalDragCancel:
                                                  _onRulerDragEnd,
                                              child: CustomPaint(
                                                painter: _RulerPainter(
                                                  pxPerMs: _pxPerMs,
                                                  scheme: scheme,
                                                ),
                                                size: Size(width, _rulerHeight),
                                              ),
                                            ),
                                          ),
                                          ...current.asMap().entries.map(
                                            (MapEntry<int, MixTrack> e) =>
                                                Positioned(
                                                  left: 0,
                                                  top:
                                                      _rulerHeight +
                                                      e.key * laneHeight,
                                                  child: _laneGesture(
                                                    context,
                                                    e.value,
                                                    e.key,
                                                    width,
                                                    scheme,
                                                    laneHeight,
                                                  ),
                                                ),
                                          ),
                                          Positioned.fill(
                                            child: IgnorePointer(
                                              child: CustomPaint(
                                                painter: _OverlayPainter(
                                                  pxPerMs: _pxPerMs,
                                                  scheme: scheme,
                                                  selection: _c.selection,
                                                  hasSelection: _c.hasSelection,
                                                  playheadMs: _c.playheadMs,
                                                  rulerHeight: _rulerHeight,
                                                  activeHandle: _activeHandle,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ),
                      ),
                      _panBar(maxExtent, scheme, theme),
                    ],
                  );
                },
          );
          final double? fixedHeight = widget.height;
          return ColoredBox(
            color: scheme.surfaceContainerLow,
            child: fixedHeight == null
                ? timeline
                : SizedBox(height: fixedHeight, child: timeline),
          );
        },
      ),
    );
  }

  // ---------- 双指缩放（原始指针，不与单指拖拽/选区手势抢占竞技场） ----------

  void _onPointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) _beginPinch();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length >= 2) _updatePinch();
  }

  void _onPointerUp(PointerUpEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) _pinchStartDistance = 0;
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) _pinchStartDistance = 0;
  }

  void _beginPinch() {
    final List<Offset> p = _pointers.values.take(2).toList();
    if (p.length < 2) return;
    _pinchStartDistance = math.max(8.0, (p[0].dx - p[1].dx).abs());
    _pinchStartZoom = _c.zoom;
    final double midX = (p[0].dx + p[1].dx) / 2 - _headerWidth;
    final double scroll = _horizontal.hasClients ? _horizontal.offset : 0.0;
    _pinchAnchorMs = ((midX + scroll) / _pxPerMs).round().clamp(
      0,
      _totalMs.toInt(),
    );
  }

  void _updatePinch() {
    if (_pinchStartDistance <= 0) {
      _beginPinch();
      return;
    }
    final List<Offset> p = _pointers.values.take(2).toList();
    if (p.length < 2) return;
    final double distance = math.max(8.0, (p[0].dx - p[1].dx).abs());
    final double next = (_pinchStartZoom * distance / _pinchStartDistance)
        .clamp(0.02, 16)
        .toDouble();
    if ((next - _c.zoom).abs() < 0.005) return;
    _c.setZoom(next);
    final double px = pxPerMsOf(next);
    _c.setViewportAnchor((_pinchAnchorMs - _viewportWidth / (2 * px)).round());
  }

  // ---------- 标尺带：试听条与选区把手分离（PRD §17.3） ----------

  /// 标尺带分上下两层命中区：靠近选区边界时拖选区把手，其余位置拖试听条。
  /// 二者互不影响：拖选区绝不移动播放头，拖试听条也绝不改动选区。
  /// 0 未靠近，1 起点把手，2 终点把手。两点都很近时取更近的一侧。
  int _nearSelectionHandle(double x) {
    if (!_c.hasSelection) return 0;
    final double left = _c.selection.startMs * _pxPerMs;
    final double right = _c.selection.endMs * _pxPerMs;
    final double toStart = (x - left).abs();
    final double toEnd = (x - right).abs();
    if (toStart > _handleGrip && toEnd > _handleGrip) return 0;
    return toStart <= toEnd ? 1 : 2;
  }

  void _onRulerDragStart(DragStartDetails d) {
    final double x = d.localPosition.dx;
    final int handle = _nearSelectionHandle(x);
    if (handle == 1) {
      _mode = _DragMode.selectStart;
      _selectionAnchorMs = _c.selection.endMs;
      _activeHandle = 1;
    } else if (handle == 2) {
      _mode = _DragMode.selectEnd;
      _selectionAnchorMs = _c.selection.startMs;
      _activeHandle = 2;
    } else if (d.localPosition.dy >= _rulerHeight / 2) {
      // 片段铺满轨道后没有空白可拖。标尺下半段仍可拉出时间选区，供分割后删除。
      _mode = _DragMode.select;
      _anchorMs = _msOf(x);
      _activeHandle = -1;
      _c.setSelection(_anchorMs, _anchorMs);
    } else {
      _mode = _DragMode.playhead;
      _activeHandle = 0;
      _c.movePlayhead(_msOf(x));
    }
    setState(() {});
  }

  void _onRulerDragUpdate(DragUpdateDetails d) {
    final int ms = _msOf(d.localPosition.dx);
    switch (_mode) {
      case _DragMode.playhead:
        _c.movePlayhead(ms);
      case _DragMode.select:
        _c.setSelection(_anchorMs, _c.snapMs(ms, ignore: _anchorMs));
      case _DragMode.selectStart:
        _c.setSelection(
          _c.snapMs(ms, ignore: _c.selection.startMs),
          _selectionAnchorMs,
        );
      case _DragMode.selectEnd:
        _c.setSelection(
          _selectionAnchorMs,
          _c.snapMs(ms, ignore: _c.selection.endMs),
        );
      default:
        break;
    }
  }

  void _onRulerDragEnd() {
    _mode = _DragMode.none;
    if (_activeHandle != -1) setState(() => _activeHandle = -1);
  }

  Widget _panBar(double maxExtent, ColorScheme scheme, ThemeData theme) {
    final int anchor = _c.viewportAnchorMs;
    final int visible = (_viewportWidth / _pxPerMs).round();
    return ClipRect(
      child: SizedBox(
      height: _panHeight,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 2,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
        ),
        child: Row(
        children: <Widget>[
          SizedBox(
            width: 26,
            child: IconButton(
              tooltip: '回到起点',
              padding: EdgeInsets.zero,
              iconSize: 16,
              icon: const Icon(Icons.first_page_rounded),
              color: scheme.onSurfaceVariant,
              onPressed: () => _c.focusOn(0),
            ),
          ),
          Icon(
            Icons.swap_horiz_rounded,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
          Expanded(
            child: Slider(
              value: _scrollFraction.clamp(0.0, 1.0).toDouble(),
              onChanged: maxExtent <= 0
                  ? null
                  : (double v) {
                      _scrollFraction = v;
                      final double px = v * maxExtent;
                      if (_horizontal.hasClients) _horizontal.jumpTo(px);
                      _c.setViewportAnchor((px / _pxPerMs).round());
                      setState(() {});
                    },
            ),
          ),
          Text(
            '${formatShortTimecode(anchor)} → ${formatShortTimecode(anchor + visible)}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          SizedBox(
            width: 26,
            child: IconButton(
              tooltip: '定位播放头',
              padding: EdgeInsets.zero,
              iconSize: 16,
              icon: const Icon(Icons.my_location_rounded),
              color: scheme.primary,
              onPressed: () => _c.focusOn(_c.playheadMs),
            ),
          ),
          const SizedBox(width: 6),
        ],
        ),
      ),
      ),
    );
  }

  Widget _laneGesture(
    BuildContext context,
    MixTrack track,
    int index,
    double width,
    ColorScheme scheme,
    double laneHeight,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (TapUpDetails d) {
        final MixClip? hit = _hitClip(track, d.localPosition.dx);
        if (hit != null) {
          _c.selectClip(track.id, hit.id);
        } else {
          // 点击空白只定位试听条，保留已有选区（选区与试听条分离）。
          _c.movePlayhead(_msOf(d.localPosition.dx));
        }
      },
      onHorizontalDragStart: (DragStartDetails d) => _onDragStart(track, d),
      onHorizontalDragUpdate: (DragUpdateDetails d) => _onDragUpdate(track, d),
      onHorizontalDragEnd: (DragEndDetails d) {
        if (_mode == _DragMode.move ||
            _mode == _DragMode.trimLeft ||
            _mode == _DragMode.trimRight) {
          _c.endGesture();
        }
        _mode = _DragMode.none;
        _startClip = null;
      },
      onHorizontalDragCancel: () {
        _c.endGesture();
        _mode = _DragMode.none;
        _startClip = null;
      },
      child: CustomPaint(
        painter: _LanePainter(
          pxPerMs: _pxPerMs,
          scheme: scheme,
          color: mixTrackColor(scheme, index),
          peaks: _c.peaksOf(track.id),
          clipPeaks: (MixClip clip) => _c.peaksFor(track, clip),
          track: track,
          selectedClipId: _c.selectedClipId,
        ),
        size: Size(width, laneHeight),
      ),
    );
  }

  MixClip? _hitClip(MixTrack track, double x) {
    final int ms = _msOf(x);
    for (final MixClip clip in track.clips) {
      if (ms >= clip.offsetMs && ms <= clip.endMs) return clip;
    }
    return null;
  }

  void _onDragStart(MixTrack track, DragStartDetails d) {
    final double x = d.localPosition.dx;
    final MixClip? hit = _hitClip(track, x);
    _startX = x;
    _trackId = track.id;
    _startClip = hit;
    _anchorMs = _msOf(x);
    if (hit == null) {
      _mode = _DragMode.select;
      _c.setSelection(_anchorMs, _anchorMs);
      return;
    }
    _c.selectClip(track.id, hit.id);
    final double left = hit.offsetMs * _pxPerMs;
    final double right = hit.endMs * _pxPerMs;
    if ((x - left).abs() <= _edgeGrip && (right - left) > _edgeGrip * 3) {
      _mode = _DragMode.trimLeft;
    } else if ((x - right).abs() <= _edgeGrip &&
        (right - left) > _edgeGrip * 3) {
      _mode = _DragMode.trimRight;
    } else {
      _mode = _DragMode.move;
    }
    _c.beginGesture();
  }

  void _onDragUpdate(MixTrack track, DragUpdateDetails d) {
    final double dx = d.localPosition.dx - _startX;
    final int delta = (dx / _pxPerMs).round();
    if (_mode == _DragMode.select) {
      // 建立选区不联动试听条；边界吸附到片段 / 播放头 / 网格。
      _c.setSelection(_anchorMs, _c.snapMs(_msOf(d.localPosition.dx)));
      return;
    }
    final MixClip? start = _startClip;
    if (start == null) return;
    switch (_mode) {
      case _DragMode.move:
        _c.updateClip(
          _trackId,
          start.id,
          offsetMs: _c.snapMs(start.offsetMs + delta, ignore: start.offsetMs)
              .clamp(0, 1 << 31),
        );
      case _DragMode.trimLeft:
        // 左边缘移动：源内起点与合成时间轴起点同步位移，右边界保持不动。
        final int minDelta = math.max(-start.sourceStartMs, -start.offsetMs);
        final int maxDelta = start.lengthMs - MixClip.minLengthMs;
        final int target = _c.snapMs(start.offsetMs + delta, ignore: start.offsetMs);
        final int applied = (target - start.offsetMs).clamp(minDelta, maxDelta).toInt();
        _c.updateClip(
          _trackId,
          start.id,
          sourceStartMs: start.sourceStartMs + applied,
          offsetMs: start.offsetMs + applied,
          fadeInMs: 0,
        );
      case _DragMode.trimRight:
        final int target = _c.snapMs(start.endMs + delta, ignore: start.endMs);
        _c.updateClip(
          _trackId,
          start.id,
          sourceEndMs: (start.sourceEndMs + target - start.endMs).clamp(
            start.sourceStartMs + MixClip.minLengthMs,
            track.source.durationMs,
          ),
          fadeOutMs: 0,
        );
      case _DragMode.none:
      case _DragMode.select:
      case _DragMode.playhead:
      case _DragMode.selectStart:
      case _DragMode.selectEnd:
        break;
    }
  }
}

/// 左侧轨头：轨号、名称、静音/独奏、轨级音量、删除。
class _TrackHeader extends StatelessWidget {
  const _TrackHeader({
    required this.controller,
    required this.track,
    required this.index,
    required this.color,
    required this.height,
  });

  final MixController controller;
  final MixTrack track;
  final int index;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    // 横屏/小屏下轨道行被压缩，隐藏次要文字避免轨头 Column 溢出。
    final bool tight = height < 80;
    return Container(
      height: height,
      width: _headerWidth,
      decoration: BoxDecoration(
        color: index.isEven
            ? scheme.surfaceContainerLow
            : scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
          right: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      padding: EdgeInsets.fromLTRB(8, tight ? 1 : 6, 4, tight ? 1 : 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              CircleAvatar(
                radius: 9,
                backgroundColor: color,
                child: Text(
                  '${index + 1}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 9,
                    color: scheme.surface,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  track.source.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (!tight)
            Text(
              '${track.clips.length} 片段 · ${track.gainDb.toStringAsFixed(0)} dB',
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 9,
                color: scheme.onSurfaceVariant,
              ),
            ),
          if (!tight) const Spacer(),
          Row(
            children: <Widget>[
              SizedBox(
                width: 28,
                height: 24,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 15,
                  tooltip: track.muted ? '取消静音' : '静音此轨',
                  icon: Icon(
                    track.muted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    color: track.muted ? scheme.error : scheme.onSurfaceVariant,
                  ),
                  onPressed: () =>
                      controller.updateTrack(track.id, muted: !track.muted),
                ),
              ),
              SizedBox(
                width: 28,
                height: 24,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 15,
                  tooltip: '删除音轨',
                  icon: Icon(
                    Icons.close_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () => controller.removeTrack(track.id),
                ),
              ),
              if (!tight)
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 2,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 5,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 8,
                      ),
                    ),
                    child: Slider(
                      value: track.gainDb.clamp(-24, 12).toDouble(),
                      min: -24,
                      max: 12,
                      onChanged: (double v) =>
                          controller.updateTrack(track.id, gainDb: v),
                      onChangeStart: (double v) => controller.beginGesture(),
                      onChangeEnd: (double v) => controller.endGesture(),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 时间标尺：按 nice step 绘制刻度与 mm:ss 标签。
class _RulerPainter extends CustomPainter {
  const _RulerPainter({required this.pxPerMs, required this.scheme});

  final double pxPerMs;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint bg = Paint()..color = scheme.surfaceContainerHighest;
    canvas.drawRect(Offset.zero & size, bg);
    final Paint tick = Paint()
      ..color = scheme.onSurfaceVariant.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    final TextStyle style = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: 10,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    final double step = _niceStep(size.width / pxPerMs, size.width);
    for (double ms = 0; ms <= size.width / pxPerMs + step; ms += step) {
      final double x = ms * pxPerMs;
      if (x > size.width) break;
      canvas.drawLine(Offset(x, size.height - 7), Offset(x, size.height), tick);
      final TextPainter tp = TextPainter(
        text: TextSpan(text: formatShortTimecode(ms.round()), style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, 15));
    }
  }

  double _niceStep(double visibleMs, double width) {
    const List<int> candidates = <int>[
      500,
      1000,
      2000,
      5000,
      10000,
      15000,
      30000,
      60000,
      120000,
      300000,
      600000,
      1800000,
      3600000,
    ];
    final double minMsPerLabel = visibleMs / (width / 72);
    for (final int c in candidates) {
      if (c >= minMsPerLabel) return c.toDouble();
    }
    return candidates.last.toDouble();
  }

  @override
  bool shouldRepaint(_RulerPainter old) =>
      old.pxPerMs != pxPerMs || old.scheme != scheme;
}

/// 单轨波形行：背景/网格 + 每个片段的波形、选中框、边缘手柄、淡变提示与标签。
class _LanePainter extends CustomPainter {
  const _LanePainter({
    required this.pxPerMs,
    required this.scheme,
    required this.color,
    required this.peaks,
    required this.clipPeaks,
    required this.track,
    required this.selectedClipId,
  });

  final double pxPerMs;
  final ColorScheme scheme;
  final Color color;
  final List<double> peaks;
  final List<double> Function(MixClip clip) clipPeaks;
  final MixTrack track;
  final String selectedClipId;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint bg = Paint()
      ..color = scheme.surfaceContainerLow.withValues(alpha: 0.6);
    canvas.drawRect(Offset.zero & size, bg);
    final Paint grid = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    const double step = 2000;
    for (double ms = 0; ms * pxPerMs <= size.width; ms += step) {
      final double x = ms * pxPerMs;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(size.width, size.height - 1),
      grid,
    );

    for (final MixClip clip in track.clips) {
      _drawClip(canvas, size, clip);
    }
  }

  void _drawClip(Canvas canvas, Size size, MixClip clip) {
    final double left = clip.offsetMs * pxPerMs;
    final double width = clip.lengthMs * pxPerMs;
    if (left > size.width || left + width < 0) return;
    final double inset = width > 8 ? 1.5 : 0;
    final Rect rect = Rect.fromLTWH(left + inset, 8, width - inset * 2, size.height - 16);
    final bool selected = clip.id == selectedClipId;
    final double alpha = clip.muted ? 0.22 : (track.muted ? 0.32 : 0.72);
    final Paint fill = Paint()..color = color.withValues(alpha: alpha);
    final RRect box = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(box, fill);

    canvas.save();
    canvas.clipRRect(box);
    _drawWave(canvas, rect, clip);
    if (clip.muted || track.muted) {
      final Paint hatch = Paint()
        ..color = scheme.surface.withValues(alpha: 0.35)
        ..strokeWidth = 1;
      for (double x = rect.left - rect.height; x < rect.right; x += 10) {
        canvas.drawLine(
          Offset(x, rect.bottom),
          Offset(x + rect.height, rect.top),
          hatch,
        );
      }
    }
    canvas.restore();

    final Paint border = Paint()
      ..color = selected ? scheme.onSurface : color
      ..strokeWidth = selected ? 2.5 : 1.2
      ..style = PaintingStyle.stroke;
    canvas.drawRRect(box, border);

    // 左右边缘手柄：提示可拖拽裁剪。
    final Paint grip = Paint()
      ..color = scheme.onSurface.withValues(alpha: 0.75);
    final double gripWidth = math.min(6.0, width / 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(rect.left, rect.top + 4, gripWidth, rect.height - 8),
        const Radius.circular(3),
      ),
      grip,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          rect.right - gripWidth,
          rect.top + 4,
          gripWidth,
          rect.height - 8,
        ),
        const Radius.circular(3),
      ),
      grip,
    );

    // 淡入淡出斜线提示。
    final Paint fade = Paint()
      ..color = scheme.onSurface.withValues(alpha: 0.7)
      ..strokeWidth = 1.5;
    if (clip.fadeInMs > 0) {
      final double end = math.min(clip.fadeInMs * pxPerMs, rect.width);
      canvas.drawLine(
        Offset(rect.left, rect.bottom),
        Offset(rect.left + end, rect.top),
        fade,
      );
    }
    if (clip.fadeOutMs > 0) {
      final double start = math.max(0.0, rect.width - clip.fadeOutMs * pxPerMs);
      canvas.drawLine(
        Offset(rect.left + start, rect.top),
        Offset(rect.right, rect.bottom),
        fade,
      );
    }

    if (width > 42) {
      final String label = clip.muted
          ? '静音 ${formatShortTimecode(clip.lengthMs)}'
          : '${formatShortTimecode(clip.sourceStartMs)}-${formatShortTimecode(clip.sourceEndMs)}'
                ' · ${clip.gainDb == 0 ? '' : '${clip.gainDb.toStringAsFixed(0)}dB '}'
                '${formatShortTimecode(clip.lengthMs)}';
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: rect.width - 12);
      tp.paint(canvas, Offset(rect.left + 8, rect.top + 4));
    }
  }

  void _drawWave(Canvas canvas, Rect rect, MixClip clip) {
    final List<double> samples = clip.sourceUri == null ? peaks : clipPeaks(clip);
    final int duration = clip.mediaDurationMs ?? track.source.durationMs;
    if (samples.isEmpty || duration <= 0) return;
    final double msPerBucket = duration / samples.length;
    final double clipWidth = rect.width;
    final Paint wave = Paint()
      ..color = scheme.onSurface.withValues(alpha: clip.muted ? 0.35 : 0.85)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final double mid = rect.center.dy;
    final double maxH = rect.height * 0.38;
    for (int i = 0; i < samples.length; i++) {
      final double bucketStart = i * msPerBucket;
      final double bucketEnd = bucketStart + msPerBucket;
      if (bucketEnd < clip.sourceStartMs || bucketStart > clip.sourceEndMs) {
        continue;
      }
      final double rel = (bucketStart - clip.sourceStartMs) / clip.lengthMs;
      final double x = rect.left + rel * clipWidth;
      if (x < rect.left - 2 || x > rect.right + 2) continue;
      final double h = samples[i].clamp(0.04, 1.0) * maxH;
      canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), wave);
    }
  }

  @override
  bool shouldRepaint(_LanePainter old) =>
      old.pxPerMs != pxPerMs ||
      old.scheme != scheme ||
      old.selectedClipId != selectedClipId ||
      !identical(old.peaks, peaks) ||
      old.track != track;
}

/// 跨轨的选区高亮、选区边界把手与试听条（不拦截手势，命中由标尺带处理）。
class _OverlayPainter extends CustomPainter {
  const _OverlayPainter({
    required this.pxPerMs,
    required this.scheme,
    required this.selection,
    required this.hasSelection,
    required this.playheadMs,
    required this.rulerHeight,
    this.activeHandle = -1,
  });

  final double pxPerMs;
  final ColorScheme scheme;
  final TrimRange selection;
  final bool hasSelection;
  final int playheadMs;
  final double rulerHeight;
  final int activeHandle;

  @override
  void paint(Canvas canvas, Size size) {
    if (hasSelection) {
      final double left = selection.startMs * pxPerMs;
      final double right = selection.endMs * pxPerMs;
      final Paint shade = Paint()
        ..color = scheme.primary.withValues(alpha: 0.13);
      canvas.drawRect(
        Rect.fromLTWH(
          left,
          rulerHeight,
          right - left,
          size.height - rulerHeight,
        ),
        shade,
      );
      final Paint edge = Paint()
        ..color = scheme.primary
        ..strokeWidth = 1.5;
      canvas.drawLine(
        Offset(left, rulerHeight),
        Offset(left, size.height),
        edge,
      );
      canvas.drawLine(
        Offset(right, rulerHeight),
        Offset(right, size.height),
        edge,
      );
    }
    final double x = playheadMs * pxPerMs;
    if (x >= 0 && x <= size.width) {
    final bool active = activeHandle == 0;
    final Paint head = Paint()
      ..color = scheme.tertiary
      ..strokeWidth = active ? 3 : 2;
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), head);
    final RRect cap = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(x, 8),
        width: active ? 22 : 18,
        height: 15,
      ),
      const Radius.circular(5),
    );
    if (active) {
      canvas.drawRRect(
        cap.inflate(5),
        Paint()
          ..color = scheme.tertiary.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }
    canvas.drawRRect(cap, Paint()..color = scheme.tertiary);
    final Path arrow = Path()
      ..moveTo(x - 4, 3)
      ..lineTo(x + 4, 8)
      ..lineTo(x - 4, 13)
      ..close();
    canvas.drawPath(arrow, Paint()..color = scheme.onTertiary);
    if (active) _playheadBadge(canvas, size, x);
    }
    if (hasSelection) {
      _selectionHandle(canvas, size, selection.startMs * pxPerMs, 1);
      _selectionHandle(canvas, size, selection.endMs * pxPerMs, 2);
    }
  }

  /// 标尺上的选区起止把手。做得比试听条更宽更高，方便按住拖动。
  void _selectionHandle(Canvas canvas, Size size, double x, int index) {
    if (x < -20 || x > size.width + 20) return;
    final bool active = activeHandle == index;
    final RRect r = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(x, rulerHeight / 2),
        width: active ? 28 : 24,
        height: 28,
      ),
      const Radius.circular(8),
    );
    if (active) {
      canvas.drawRRect(
        r.inflate(5),
        Paint()
          ..color = scheme.primary.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }
    canvas.drawRRect(r, Paint()..color = scheme.primary);
    for (final double offset in <double>[-3, 3]) {
      canvas.drawLine(
        Offset(x + offset, rulerHeight / 2 - 7),
        Offset(x + offset, rulerHeight / 2 + 7),
        Paint()
          ..color = scheme.onPrimary
          ..strokeWidth = 1,
      );
    }
  }

  void _playheadBadge(Canvas canvas, Size size, double x) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: formatTimecode(playheadMs),
        style: TextStyle(
          color: scheme.onTertiary,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final double w = tp.width + 14;
    final double left = (x - w / 2).clamp(0.0, size.width - w).toDouble();
    final RRect badge = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, rulerHeight + 2, w, 20),
      const Radius.circular(7),
    );
    canvas.drawRRect(badge, Paint()..color = scheme.tertiary);
    tp.paint(canvas, Offset(left + 7, rulerHeight + 5));
  }

  @override
  bool shouldRepaint(_OverlayPainter old) =>
      old.pxPerMs != pxPerMs ||
      old.selection != selection ||
      old.hasSelection != hasSelection ||
      old.playheadMs != playheadMs ||
      old.activeHandle != activeHandle ||
      old.scheme != scheme;
}
