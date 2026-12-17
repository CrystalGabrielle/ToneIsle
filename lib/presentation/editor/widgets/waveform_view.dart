import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../application/project_controller.dart';
import '../../../domain/edit_command.dart';
import '../../../domain/edit_timeline.dart';
import '../../../domain/trim_range.dart';
import '../../../utils/file_naming.dart' show clampNum;
import '../../../utils/time_format.dart';

enum _DragMode { none, leftHandle, rightHandle, rangeMove, pan, zoom, playhead, blockMove }

/// 波形左右两侧的系统手势安全留白（逻辑像素）。
///
/// 全面屏返回手势从屏幕边缘触发，把手若贴在边缘会被系统抢走；配合
/// `EdgeGestureGuard` 的原生排除区形成双保险（PRD §15.1）。
const double waveformEdgeGutter = 18;
const double _hitTolerance = 30;
/// 标尺带顶部为试听条专用拖拽区，和选区把手分属不同高度，互不抢手势。
const double _playheadBandHeight = 30;

/// 波形 + 时间尺 + 左右双滑轴（PRD §5.3.1 / §5.5 / §15.1）。
///
/// 手势：标尺带拖动/点击试听条（可选中、可磁吸）、拖手柄改区间、
/// 拖选区整体平移、拖空白处平移视窗、双指缩放（保持焦点时间不变）。
class WaveformView extends StatefulWidget {
  const WaveformView({
    super.key,
    required this.controller,
    this.height = 236,
    this.fineMode = false,
  });

  final ProjectController controller;
  final double height;
  final bool fineMode;

  @override
  State<WaveformView> createState() => _WaveformViewState();
}

class _WaveformViewState extends State<WaveformView> {
  _DragMode _mode = _DragMode.none;
  int? _activeHandle;
  double _width = 1;
  Offset _startFocal = Offset.zero;
  late TrimRange _startRange;
  late int _startViewport;
  late double _startZoom;
  late double _startVisibleMs;
  TimelineBlock? _dragBlock;
  int _dragOffsetMs = 0;

  ProjectController get _c => widget.controller;

  double get _innerWidth => math.max(1.0, _width - waveformEdgeGutter * 2);

  double _xOf(int ms) =>
      waveformEdgeGutter + (ms - _c.viewportStartMs) / _c.visibleMs * _innerWidth;

  int _msOf(double x) => (_c.viewportStartMs +
          (x - waveformEdgeGutter) / _innerWidth * _c.visibleMs)
      .round()
      .clamp(0, _c.durationMs)
      .toInt();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _width = constraints.maxWidth;
        final ColorScheme scheme = Theme.of(context).colorScheme;
        return Semantics(
          label: '音频波形与选区，起点 ${formatTimecode(_c.range.startMs)}，终点 ${formatTimecode(_c.range.endMs)}，双指缩放时间轴',
          onIncrease: () => _c.setRange(
            _c.range.withEnd(_c.range.endMs + 100, durationMs: _c.durationMs),
          ),
          onDecrease: () => _c.setRange(
            _c.range.withEnd(_c.range.endMs - 100, durationMs: _c.durationMs),
          ),
          child: GestureDetector(
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            onScaleEnd: _onScaleEnd,
            onTapUp: (TapUpDetails d) {
              if (_c.durationMs > 0) _c.movePlayhead(_msOf(d.localPosition.dx));
            },
            child: AnimatedBuilder(
              animation: _c,
              builder: (BuildContext context, Widget? child) => CustomPaint(
                painter: WaveformPainter(
                  peaks: _c.peaks,
                  commands: _c.commands,
                  range: _c.range,
                  viewportStartMs: _c.viewportStartMs,
                  visibleMs: _c.visibleMs,
                  durationMs: _c.durationMs,
                  playheadMs: _c.playheadMs,
                  zoom: _c.zoom,
                  scheme: scheme,
                  gutter: waveformEdgeGutter,
                  activeHandle: _activeHandle,
                  dragBlock: _dragBlock,
                  dragOffsetMs: _dragOffsetMs,
                ),
                size: Size(constraints.maxWidth, widget.height),
              ),
            ),
          ),
        );
      },
    );
  }

  void _onScaleStart(ScaleStartDetails d) {
    _startFocal = d.localFocalPoint;
    _startRange = _c.range;
    _startViewport = _c.viewportStartMs;
    _startZoom = _c.zoom;
    _startVisibleMs = _c.visibleMs;
    if (d.pointerCount > 1) {
      _mode = _DragMode.zoom;
      setState(() => _activeHandle = null);
      return;
    }
    final double x = d.localFocalPoint.dx;
    // 标尺带 = 试听条轨道：点击即选中并定位，拖动连续定位（可磁吸到选区）。
    if (d.localFocalPoint.dy <= _playheadBandHeight) {
      _mode = _DragMode.playhead;
      setState(() => _activeHandle = 2);
      _c.movePlayhead(_msOf(x));
      return;
    }
    final double lx = _xOf(_startRange.startMs);
    final double rx = _xOf(_startRange.endMs);
    if ((x - lx).abs() <= _hitTolerance) {
      _mode = _DragMode.leftHandle;
      setState(() => _activeHandle = 0);
    } else if ((x - rx).abs() <= _hitTolerance) {
      _mode = _DragMode.rightHandle;
      setState(() => _activeHandle = 1);
    } else {
      final TimelineBlock? block = _blockAt(x);
      if (block != null) {
        _mode = _DragMode.blockMove;
        _dragBlock = block;
        _dragOffsetMs = block.offsetMs;
        setState(() => _activeHandle = null);
      } else if (x > lx && x < rx) {
        _mode = _DragMode.rangeMove;
        setState(() => _activeHandle = null);
      } else {
        _mode = _DragMode.pan;
        setState(() => _activeHandle = null);
      }
    }
  }

  TimelineBlock? _blockAt(double x) {
    final List<TimelineBlock> blocks = EditTimeline.layout(
      durationMs: _c.durationMs,
      commands: _c.commands,
    );
    for (final TimelineBlock block in blocks.reversed) {
      final double left = _xOf(block.offsetMs);
      final double right = _xOf(block.endMs);
      if (x >= left && x <= right) return block;
    }
    return null;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (_mode == _DragMode.none || _c.durationMs <= 0) return;
    final double dx = d.localFocalPoint.dx - _startFocal.dx;
    final double factor = widget.fineMode ? 0.1 : 1.0;

    if (_mode == _DragMode.playhead) {
      _c.movePlayhead(_msOf(d.localFocalPoint.dx));
      return;
    }

    if (_mode == _DragMode.blockMove && _dragBlock != null) {
      final int deltaMs = (dx / _innerWidth * _startVisibleMs).round();
      final int maxOffset = math.max(0, _c.durationMs - _dragBlock!.lengthMs);
      final int next = (_dragBlock!.offsetMs + deltaMs).clamp(0, maxOffset).toInt();
      setState(() {
        _dragOffsetMs = _c.snap(next, ignore: _dragBlock!.offsetMs);
      });
      return;
    }

    if (_mode == _DragMode.zoom) {
      final double focalMs =
          _startViewport + ((_startFocal.dx - waveformEdgeGutter) / _innerWidth) * _startVisibleMs;
      final double nextZoom = clampNum(_startZoom * d.scale, 1, 64);
      final double nextVisible = _c.durationMs / nextZoom;
      final int nextStart = (focalMs -
              ((d.localFocalPoint.dx - waveformEdgeGutter) / _innerWidth) * nextVisible)
          .round();
      _c.zoomTo(nextZoom, nextStart);
      return;
    }

    final int deltaMs = (dx / _innerWidth * _startVisibleMs * factor).round();
    switch (_mode) {
      case _DragMode.leftHandle:
        _c.setRange(_startRange.withStart(
            _c.snap(_startRange.startMs + deltaMs, ignore: _startRange.startMs),
            durationMs: _c.durationMs));
      case _DragMode.rightHandle:
        _c.setRange(_startRange.withEnd(
            _c.snap(_startRange.endMs + deltaMs, ignore: _startRange.endMs),
            durationMs: _c.durationMs));
      case _DragMode.rangeMove:
        _c.setRange(_startRange.shifted(deltaMs, durationMs: _c.durationMs));
      case _DragMode.pan:
        _c.setViewportStart(_startViewport - deltaMs);
      case _DragMode.zoom:
      case _DragMode.playhead:
      case _DragMode.blockMove:
      case _DragMode.none:
        break;
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final TimelineBlock? block = _dragBlock;
    final int offset = _dragOffsetMs;
    _mode = _DragMode.none;
    _dragBlock = null;
    if (block != null && (offset - block.offsetMs).abs() >= 20) {
      _c.placeBlock(
        sourceStartMs: block.sourceStartMs,
        sourceEndMs: block.sourceEndMs,
        offsetMs: offset,
      );
    }
    if (_activeHandle != null || block != null) {
      setState(() => _activeHandle = null);
    }
  }
}

/// 纯绘制层：不创建业务对象，峰值数组由原生侧分块计算后传入（PRD §7.1）。
class WaveformPainter extends CustomPainter {
  WaveformPainter({
    required this.peaks,
    required this.commands,
    required this.range,
    required this.viewportStartMs,
    required this.visibleMs,
    required this.durationMs,
    required this.playheadMs,
    required this.zoom,
    required this.scheme,
    this.gutter = waveformEdgeGutter,
    this.activeHandle,
    this.dragBlock,
    this.dragOffsetMs = 0,
  });

  final List<double> peaks;
  /// 已添加的编辑指令：在波形上直接标出删除/静音区间与参数徽标。
  final List<EditCommand> commands;
  final TrimRange range;
  final int viewportStartMs;
  final double visibleMs;
  final int durationMs;
  final int playheadMs;
  final double zoom;
  final ColorScheme scheme;
  final double gutter;
  /// 拖拽中的把手（0 左 / 1 右），用于显示时间气泡与高亮发光。
  final int? activeHandle;
  /// 正在滑动的音频块，以及它当前的时间轴位置。
  final TimelineBlock? dragBlock;
  final int dragOffsetMs;

  @override
  void paint(Canvas canvas, Size size) {
    const double rulerHeight = 22;
    const double gap = 8;
    final double top = rulerHeight + gap;
    final double waveHeight = size.height - top - 10;
    final double centerY = top + waveHeight / 2;
    final double inner = math.max(1.0, size.width - gutter * 2);

    _drawRuler(canvas, size, rulerHeight, inner);

    final Rect areaRect = Rect.fromLTWH(gutter, top, inner, waveHeight);
    final RRect area = RRect.fromRectAndRadius(areaRect, const Radius.circular(14));
    canvas.drawRRect(
        area, Paint()..color = scheme.surfaceContainerHighest.withValues(alpha: 0.55));
    // 选区底色的霓虹渐变，让「要导出的那一段」更醒目。
    final double lx = _xOf(range.startMs, size.width);
    final double rx = _xOf(range.endMs, size.width);
    canvas.save();
    canvas.clipRRect(area);
    canvas.drawRect(
      Rect.fromLTWH(lx, top, math.max(0.0, rx - lx), waveHeight),
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[
            scheme.primary.withValues(alpha: 0.16),
            scheme.tertiary.withValues(alpha: 0.10),
          ],
        ).createShader(Rect.fromLTWH(lx, top, math.max(1.0, rx - lx), waveHeight)),
    );
    _drawBlocks(canvas, size, centerY, waveHeight, inner);
    _drawExcludedMask(canvas, size, top, waveHeight, inner);
    _drawCommandMarks(canvas, size, top, waveHeight, inner);
    _drawEdgeFades(canvas, size, top, waveHeight);
    canvas.restore();
    canvas.drawRRect(
      area,
      Paint()
        ..color = scheme.outlineVariant.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    _drawHandles(canvas, size, top, waveHeight);
    _drawPlayhead(canvas, size, top, waveHeight);
  }

  double _xOf(int ms, double width) => durationMs <= 0 || visibleMs <= 0
      ? gutter
      : gutter + (ms - viewportStartMs) / visibleMs *
          math.max(1.0, width - gutter * 2);

  void _drawRuler(Canvas canvas, Size size, double rulerHeight, double inner) {
    final Paint tick = Paint()
      ..color = scheme.onSurfaceVariant.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    final TextStyle style = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: 10,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    final double step = _niceStep(visibleMs, inner);
    final double first = (viewportStartMs / step).floor() * step;
    for (double ms = first; ms <= viewportStartMs + visibleMs + step; ms += step) {
      final double x = _xOf(ms.round(), size.width);
      if (x < gutter - 1 || x > size.width - gutter + 1) continue;
      canvas.drawLine(Offset(x, rulerHeight - 6), Offset(x, rulerHeight), tick);
      final TextPainter tp = TextPainter(
        text: TextSpan(text: formatShortTimecode(ms.round()), style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      final double labelX = (x + 3).clamp(gutter, size.width - gutter - tp.width).toDouble();
      tp.paint(canvas, Offset(labelX, 1));
    }
  }

  double _niceStep(double visible, double width) {
    const List<int> candidates = <int>[
      100, 200, 500, 1000, 2000, 5000, 10000, 15000, 30000,
      60000, 120000, 300000, 600000, 1800000, 3600000,
    ];
    final double minMsPerLabel = visible / (width / 72);
    for (final int c in candidates) {
      if (c >= minMsPerLabel) return c.toDouble();
    }
    return candidates.last.toDouble();
  }

  /// 只画还在的音频块。删除和保留圈外的部分留空，不再盖斜纹。
  void _drawBlocks(
      Canvas canvas, Size size, double centerY, double waveHeight, double inner) {
    if (durationMs <= 0) return;
    final List<TimelineBlock> blocks = EditTimeline.layout(
      durationMs: durationMs,
      commands: commands,
    );
    final double msPerBucket = peaks.isEmpty ? 1 : durationMs / peaks.length;
    final double bucketWidth = msPerBucket / visibleMs * inner;
    final double strokeWidth = bucketWidth.clamp(1.2, 6.0).toDouble();
    final Paint wave = Paint()
      ..color = scheme.onPrimaryContainer
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final Paint fill = Paint()..color = scheme.primaryContainer.withValues(alpha: 0.92);
    final Paint border = Paint()
      ..color = scheme.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (final TimelineBlock block in blocks) {
      final bool dragging = dragBlock != null &&
          dragBlock!.sourceStartMs == block.sourceStartMs &&
          dragBlock!.sourceEndMs == block.sourceEndMs;
      final int offset = dragging ? dragOffsetMs : block.offsetMs;
      final double left = _xOf(offset, size.width);
      final double right = _xOf(offset + block.lengthMs, size.width);
      if (right < gutter || left > gutter + inner) continue;
      final Rect rect = Rect.fromLTRB(
        left.clamp(gutter, gutter + inner).toDouble(),
        centerY - waveHeight / 2,
        right.clamp(gutter, gutter + inner).toDouble(),
        centerY + waveHeight / 2,
      );
      if (rect.width < 2) continue;
      final RRect box = RRect.fromRectAndRadius(rect, const Radius.circular(8));
      canvas.drawRRect(box, fill);
      canvas.save();
      canvas.clipRRect(box);
      if (peaks.isNotEmpty) {
        final double pxPerMs = inner / visibleMs;
        for (double x = rect.left; x < rect.right; x += math.max(1.2, strokeWidth)) {
          final int timelineMs = offset + ((x - left) / pxPerMs).round();
          final int sourceMs = block.sourceStartMs + (timelineMs - offset);
          final int index = (sourceMs / msPerBucket).floor().clamp(0, peaks.length - 1);
          final double h = peaks[index] * waveHeight * 0.44;
          canvas.drawLine(Offset(x, centerY - h), Offset(x, centerY + h), wave);
        }
      }
      canvas.restore();
      canvas.drawRRect(box, border);
    }
  }

  void _drawExcludedMask(
      Canvas canvas, Size size, double top, double waveHeight, double inner) {
    final Paint mask = Paint()..color = scheme.onSurface.withValues(alpha: 0.13);
    final double lx = _xOf(range.startMs, size.width).clamp(gutter, gutter + inner).toDouble();
    final double rx = _xOf(range.endMs, size.width).clamp(gutter, gutter + inner).toDouble();
    if (lx > gutter) canvas.drawRect(Rect.fromLTWH(gutter, top, lx - gutter, waveHeight), mask);
    if (rx < gutter + inner) {
      canvas.drawRect(Rect.fromLTWH(rx, top, gutter + inner - rx, waveHeight), mask);
    }
  }

  /// 编辑指令的可视化：删除=红色斜纹、静音=灰色斜纹、保留=青色描边，
  /// 增益/淡变在波形顶部显示参数徽标（PRD §16.1）。
  void _drawCommandMarks(
      Canvas canvas, Size size, double top, double waveHeight, double inner) {
    int badgeCount = 0;
    for (int i = 0; i < commands.length; i++) {
      final EditCommand command = commands[i];
      // 保留和删除不再叠颜色：对应音频块要么还在，要么直接空掉。
      final bool ranged = command.type == EditCommandType.mute;
      if (!ranged) {
        _drawParamBadge(canvas, command, badgeCount++);
        continue;
      }
      final List<TimelineSegment> spans = EditTimeline.paintSpans(
        durationMs: durationMs,
        commands: commands,
        index: i,
      );
      for (final TimelineSegment span in spans) {
        _drawSpanMark(canvas, size, top, waveHeight, inner, command, span);
      }
    }
  }

  void _drawSpanMark(
    Canvas canvas,
    Size size,
    double top,
    double waveHeight,
    double inner,
    EditCommand command,
    TimelineSegment span,
  ) {
      final double lx = _xOf(span.startMs, size.width).clamp(gutter, gutter + inner).toDouble();
      final double rx = _xOf(span.endMs, size.width).clamp(gutter, gutter + inner).toDouble();
      if (rx - lx < 2) return;
      final Color color = switch (command.type) {
        EditCommandType.deleteRange => scheme.error,
        EditCommandType.mute => scheme.onSurfaceVariant,
        _ => scheme.tertiary,
      };
      final Rect rect = Rect.fromLTWH(lx, top, rx - lx, waveHeight);
      canvas.drawRect(rect, Paint()..color = color.withValues(alpha: 0.20));
      if (command.type != EditCommandType.keepRange) {
        final Paint hatch = Paint()
          ..color = color.withValues(alpha: 0.55)
          ..strokeWidth = 1.2;
        // 斜线端点会超出区间，裁剪后只留在要删除/静音的矩形内。
        canvas.save();
        canvas.clipRect(rect);
        for (double x = lx - waveHeight; x < rx; x += 9) {
          canvas.drawLine(Offset(x, rect.bottom), Offset(x + waveHeight, rect.top), hatch);
        }
        canvas.restore();
      }
      final Paint edge = Paint()
        ..color = color
        ..strokeWidth = 1.6;
      canvas.drawLine(Offset(lx, top), Offset(lx, top + waveHeight), edge);
      canvas.drawLine(Offset(rx, top), Offset(rx, top + waveHeight), edge);
      if (rx - lx > 46) {
        final String label = switch (command.type) {
          EditCommandType.deleteRange => '删除',
          EditCommandType.mute => '静音',
          _ => '保留',
        };
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final double tx = (lx + 5).clamp(gutter, size.width - gutter - tp.width).toDouble();
        tp.paint(canvas, Offset(tx, top + waveHeight - tp.height - 6));
      }
  }

  void _drawParamBadge(Canvas canvas, EditCommand command, int index) {
    final num? db = command.params['db'];
    final num? seconds = command.params['seconds'];
    final String text = switch (command.type) {
      EditCommandType.gain when db != null =>
        '${db > 0 ? '+' : ''}${db.toStringAsFixed(0)} dB',
      EditCommandType.fadeIn when seconds != null => '淡入 ${seconds.toStringAsFixed(1)}s',
      EditCommandType.fadeOut when seconds != null => '淡出 ${seconds.toStringAsFixed(1)}s',
      _ => '',
    };
    if (text.isEmpty) return;
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: scheme.onPrimary, fontSize: 10, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final RRect badge = RRect.fromRectAndRadius(
      Rect.fromLTWH(gutter + 6 + index * 8, 34 + index * 20, tp.width + 12, tp.height + 6),
      const Radius.circular(6),
    );
    canvas.drawRRect(badge, Paint()..color = scheme.primary.withValues(alpha: 0.85));
    tp.paint(canvas, Offset(badge.left + 6, badge.top + 3));
  }

  /// 左右留白区的渐隐遮罩，暗示内容可继续向内平移，同时弱化贴边视觉。
  void _drawEdgeFades(Canvas canvas, Size size, double top, double waveHeight) {
    for (final bool left in <bool>[true, false]) {
      final Rect r = left
          ? Rect.fromLTWH(gutter, top, 14, waveHeight)
          : Rect.fromLTWH(size.width - gutter - 14, top, 14, waveHeight);
      final Color base = scheme.surfaceContainerHighest.withValues(alpha: 0.35);
      canvas.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: left ? Alignment.centerLeft : Alignment.centerRight,
            end: left ? Alignment.centerRight : Alignment.centerLeft,
            colors: <Color>[base, base.withValues(alpha: 0)],
          ).createShader(r),
      );
    }
  }

  void _drawHandles(Canvas canvas, Size size, double top, double waveHeight) {
    final Paint line = Paint()
      ..color = scheme.primary
      ..strokeWidth = 2;
    final Paint grip = Paint()..color = scheme.primary;
    final List<int> values = <int>[range.startMs, range.endMs];
    for (int i = 0; i < values.length; i++) {
      final double x = _xOf(values[i], size.width);
      if (x < gutter - 20 || x > size.width - gutter + 20) continue;
      final bool active = activeHandle == i;
      canvas.drawLine(Offset(x, top), Offset(x, top + waveHeight), line);
      final double gripHeight = (waveHeight * (active ? 0.40 : 0.34)).clamp(28.0, 84.0).toDouble();
      final double gripWidth = active ? 16 : 14;
      final RRect r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, top + waveHeight / 2), width: gripWidth, height: gripHeight),
        const Radius.circular(7),
      );
      if (active) {
        canvas.drawRRect(
          r.inflate(6),
          Paint()
            ..color = scheme.primary.withValues(alpha: 0.32)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
        );
      }
      canvas.drawRRect(r, grip);
      for (final double offset in <double>[-2.5, 2.5]) {
        canvas.drawLine(
          Offset(x + offset, top + waveHeight / 2 - 7),
          Offset(x + offset, top + waveHeight / 2 + 7),
          Paint()
            ..color = scheme.onPrimary
            ..strokeWidth = 1.2
            ..strokeCap = StrokeCap.round,
        );
      }
      if (active) _drawTimeBadge(canvas, size, x, top, values[i]);
    }
  }

  /// 拖拽时跟随把手的时间气泡，避免来回看下方摘要条。
  void _drawTimeBadge(Canvas canvas, Size size, double x, double top, int ms,
      [Color? color]) {
    const double height = 22;
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: formatTimecode(ms),
        style: TextStyle(
          color: scheme.onPrimary,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final double w = tp.width + 16;
    final double left = (x - w / 2).clamp(gutter, size.width - gutter - w).toDouble();
    final double bottom = top + 26;
    final RRect badge = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, bottom - height, w, height),
      const Radius.circular(8),
    );
    canvas.drawRRect(badge, Paint()..color = color ?? scheme.primary);
    tp.paint(canvas, Offset(left + 8, bottom - height + 4));
  }

  /// 试听条（播放头）：标尺带里可拖动的醒目把手 + 贯穿波形的竖线，
  /// 选中/拖动时发光并显示时间气泡；与选区的两个把手颜色、高度均不同。
  void _drawPlayhead(Canvas canvas, Size size, double top, double waveHeight) {
    final double x = _xOf(playheadMs, size.width);
    if (x < gutter || x > size.width - gutter) return;
    final bool active = activeHandle == 2;
    final Color color = scheme.tertiary;
    canvas.drawLine(
      Offset(x, top - 2),
      Offset(x, top + waveHeight),
      Paint()
        ..color = color
        ..strokeWidth = active ? 3 : 2,
    );
    final RRect cap = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(x, 12),
        width: active ? 24 : 19,
        height: 18,
      ),
      const Radius.circular(6),
    );
    if (active) {
      canvas.drawRRect(
        cap.inflate(6),
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }
    canvas.drawRRect(cap, Paint()..color = color);
    final Path arrow = Path()
      ..moveTo(x - 4, 6)
      ..lineTo(x + 5, 12)
      ..lineTo(x - 4, 18)
      ..close();
    canvas.drawPath(arrow, Paint()..color = scheme.onTertiary);
    if (active) _drawTimeBadge(canvas, size, x, top, playheadMs, color);
  }

  @override
  bool shouldRepaint(covariant WaveformPainter old) =>
      !identical(old.commands, commands) ||
      !identical(old.peaks, peaks) ||
      old.range != range ||
      old.viewportStartMs != viewportStartMs ||
      old.visibleMs != visibleMs ||
      old.durationMs != durationMs ||
      old.playheadMs != playheadMs ||
      old.zoom != zoom ||
      old.gutter != gutter ||
      old.activeHandle != activeHandle ||
      old.dragOffsetMs != dragOffsetMs ||
      old.dragBlock != dragBlock ||
      old.scheme != scheme;
}
