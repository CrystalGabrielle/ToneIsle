import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Android 全面屏返回手势排除区服务（PRD §15.1）。
///
/// 系统从屏幕左右边缘向内滑动即触发「返回」，与波形双滑轴 / 多轨时间轴的横向拖拽冲突。
/// 通过 `com.toneisle/gestures` 通道把需要独占手势的竖向带下发到原生侧，
/// 由 `View.setSystemGestureExclusionRects`（API 29+）在该高度范围内禁用系统边缘手势。
/// 系统对每条边缘保留 200dp 的系统手势区，因此这里共享 200dp 预算，超出部分自动收敛。
class GestureExclusion {
  GestureExclusion({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.toneisle/gestures');

  static const double edgeWidth = 36;
  static const double maxBandHeight = 200;

  final MethodChannel _channel;

  /// [bands] 为窗口逻辑坐标下的可交互区域，[screenWidth] 为窗口逻辑宽度。
  Future<void> apply(List<Rect> bands, double screenWidth) async {
    final List<Map<String, double>> rects = buildRects(bands, screenWidth);
    try {
      await _channel.invokeMethod<void>('setExclusionRects', <String, Object?>{
        'rects': rects,
      });
    } on Object {
      // 单元测试 / 非 Android 平台无此通道：界面逻辑照常工作，仅不启用系统手势排除。
    }
  }

  /// 把交互区域转换成左右贴边的排除矩形，并遵守 200dp 的每侧总预算。
  /// 独立成纯函数便于单测，不依赖平台通道。
  static List<Map<String, double>> buildRects(List<Rect> bands, double screenWidth) {
    final List<Map<String, double>> rects = <Map<String, double>>[];
    if (screenWidth <= 0) return rects;
    double budget = maxBandHeight;
    for (final Rect band in bands) {
      if (budget <= 0) break;
      final double height = math.min(math.max(0.0, band.height), budget);
      if (height <= 0) continue;
      final double top = band.center.dy - height / 2;
      final double bottom = top + height;
      rects.add(<String, double>{
        'left': 0,
        'top': top,
        'right': edgeWidth,
        'bottom': bottom,
      });
      rects.add(<String, double>{
        'left': screenWidth - edgeWidth,
        'top': top,
        'right': screenWidth,
        'bottom': bottom,
      });
      budget -= height;
    }
    return rects;
  }

  Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clearExclusionRects');
    } on Object {
      // 同上。
    }
  }
}

/// 把自身所在的矩形注册为边缘手势排除区，并在布局 / 窗口尺寸变化时刷新。
///
/// 只下发几何信息，不参与绘制与命中测试；页面销毁时自动清除，避免影响其他页面。
class EdgeGestureGuard extends StatefulWidget {
  const EdgeGestureGuard({
    super.key,
    required this.child,
    this.exclusion,
    this.bandHeight,
    this.bandAlignment = Alignment.center,
  });

  final Widget child;
  /// 仅供测试注入替身。
  final GestureExclusion? exclusion;
  /// 只把自身区域中的这段高度注册为排除区（例如时间轴卡片内实际有轨道的内容高度）。
  final double? bandHeight;
  /// 排除区在本组件内的竖向锚点：默认居中，时间轴用顶部对齐。
  final Alignment bandAlignment;

  @override
  State<EdgeGestureGuard> createState() => _EdgeGestureGuardState();
}

class _EdgeGestureGuardState extends State<EdgeGestureGuard>
    with WidgetsBindingObserver {
  late final GestureExclusion _exclusion =
      widget.exclusion ?? GestureExclusion();
  Rect? _lastBand;
  double _lastWidth = -1;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void didChangeMetrics() {
    _schedule();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_exclusion.clear());
    super.dispose();
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      unawaited(_sync());
    });
  }

  Future<void> _sync() async {
    if (!mounted) return;
    final RenderObject? object = context.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) return;
    final double height = math.min(
        object.size.height, widget.bandHeight ?? object.size.height);
    final double top = switch (widget.bandAlignment.y) {
      < 0 => 0.0,
      > 0 => object.size.height - height,
      _ => (object.size.height - height) / 2,
    };
    final Offset origin = object.localToGlobal(Offset.zero);
    final Rect band =
        Rect.fromLTWH(origin.dx, origin.dy + top, object.size.width, height);
    final double width = MediaQuery.maybeSizeOf(context)?.width ??
        View.of(context).physicalSize.width / View.of(context).devicePixelRatio;
    final Rect? last = _lastBand;
    if (last != null &&
        (last.top - band.top).abs() < 1 &&
        (last.bottom - band.bottom).abs() < 1 &&
        (_lastWidth - width).abs() < 1) {
      return;
    }
    _lastBand = band;
    _lastWidth = width;
    await _exclusion.apply(<Rect>[band], width);
  }

  @override
  Widget build(BuildContext context) {
    _schedule();
    return widget.child;
  }
}
