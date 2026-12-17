import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 音屿 | ToneIsle 品牌色板（PRD §15.2）。
///
/// 深空蓝底 + 靛蓝/青绿霓虹：既呼应「声音的岛」，也保持小尺寸下的辨识度。
class BrandColors {
  BrandColors._();

  static const Color deep = Color(0xFF060C20);
  static const Color navy = Color(0xFF101F4C);
  static const Color indigo = Color(0xFF4A6CFF);
  static const Color cyan = Color(0xFF25E6D9);
  static const Color glow = Color(0xFF7AD7FF);
}

/// 矢量绘制的品牌标识：科技环 + 音屿地平线 + 对称声波。
///
/// 纯 CustomPainter，无图片资源依赖，任意尺寸与深浅主题下都清晰；
/// 与 Android 自适应启动图标使用同一套视觉语言。
class BrandLogo extends StatelessWidget {
  const BrandLogo({
    super.key,
    this.size = 44,
    this.glow = true,
    this.semanticLabel = '音屿 ToneIsle 品牌标识',
  });

  final double size;
  final bool glow;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel,
      image: semanticLabel != null,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: BrandLogoPainter(glow: glow)),
      ),
    );
  }
}

/// 单独暴露 painter，便于启动图 / 测试复用。
class BrandLogoPainter extends CustomPainter {
  const BrandLogoPainter({this.glow = true});

  final bool glow;

  static const List<double> _amplitudes = <double>[
    0.10, 0.19, 0.32, 0.46, 0.28, 0.17, 0.38, 0.24, 0.13,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final double s = math.min(size.width, size.height);
    final Rect square = Rect.fromLTWH((size.width - s) / 2, (size.height - s) / 2, s, s);
    canvas.save();
    canvas.translate(square.left, square.top);

    final RRect base = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, s, s),
      Radius.circular(s * 0.24),
    );
    canvas.drawRRect(
      base,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[BrandColors.navy, BrandColors.indigo, BrandColors.deep],
          stops: <double>[0.0, 0.52, 1.0],
        ).createShader(Rect.fromLTWH(0, 0, s, s)),
    );

    canvas.save();
    canvas.clipRRect(base);
    _drawGrid(canvas, s);
    _drawGlow(canvas, s);
    _drawRings(canvas, s);
    _drawIsland(canvas, s);
    _drawWave(canvas, s);
    canvas.restore();

    canvas.drawRRect(
      base,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            BrandColors.glow.withValues(alpha: 0.55),
            BrandColors.cyan.withValues(alpha: 0.12),
          ],
        ).createShader(Rect.fromLTWH(0, 0, s, s))
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, s * 0.014),
    );
    canvas.restore();
  }

  void _drawGrid(Canvas canvas, double s) {
    final Paint grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.055)
      ..strokeWidth = math.max(0.5, s * 0.004);
    for (double v = s * 0.16; v < s; v += s * 0.16) {
      canvas.drawLine(Offset(v, 0), Offset(v, s), grid);
      canvas.drawLine(Offset(0, v), Offset(s, v), grid);
    }
  }

  void _drawGlow(Canvas canvas, double s) {
    if (!glow) return;
    final Rect r = Rect.fromLTWH(s * 0.14, s * 0.12, s * 0.72, s * 0.72);
    canvas.drawRect(
      r,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            BrandColors.cyan.withValues(alpha: 0.30),
            BrandColors.indigo.withValues(alpha: 0.12),
            Colors.transparent,
          ],
          stops: const <double>[0.0, 0.55, 1.0],
        ).createShader(r),
    );
  }

  void _drawRings(Canvas canvas, double s) {
    final Offset center = Offset(s * 0.5, s * 0.5);
    final Paint thin = Paint()
      ..color = BrandColors.glow.withValues(alpha: 0.30)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, s * 0.009);
    canvas.drawCircle(center, s * 0.355, thin);
    canvas.drawCircle(center, s * 0.435, thin);
    final Paint arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.5, s * 0.026);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: s * 0.355),
      -2.5,
      1.15,
      false,
      arc..color = BrandColors.cyan,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: s * 0.435),
      0.55,
      0.85,
      false,
      arc..color = BrandColors.indigo,
    );
    canvas.drawCircle(
      Offset(s * 0.79, s * 0.24),
      math.max(1.6, s * 0.022),
      Paint()..color = BrandColors.glow,
    );
  }

  /// 岛的轮廓与水平线：声音浮出水面。
  void _drawIsland(Canvas canvas, double s) {
    final Path hill = Path()
      ..moveTo(s * 0.16, s * 0.72)
      ..quadraticBezierTo(s * 0.50, s * 0.52, s * 0.84, s * 0.72);
    canvas.drawPath(
      hill,
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[
            BrandColors.indigo.withValues(alpha: 0.20),
            BrandColors.cyan.withValues(alpha: 0.85),
            BrandColors.indigo.withValues(alpha: 0.20),
          ],
        ).createShader(Rect.fromLTWH(s * 0.16, s * 0.52, s * 0.68, s * 0.2))
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.6, s * 0.022)
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(s * 0.22, s * 0.78),
      Offset(s * 0.78, s * 0.78),
      Paint()
        ..color = BrandColors.glow.withValues(alpha: 0.45)
        ..strokeWidth = math.max(1.0, s * 0.012)
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawWave(Canvas canvas, double s) {
    const int n = 9;
    final double start = s * 0.27;
    final double step = s * 0.46 / (n - 1);
    final double centerY = s * 0.45;
    final Paint bar = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[BrandColors.glow, BrandColors.cyan, BrandColors.indigo],
      ).createShader(Rect.fromLTWH(0, s * 0.2, s * 0.5, s * 0.5))
      ..strokeWidth = math.max(2.0, s * 0.032)
      ..strokeCap = StrokeCap.round;
    if (glow) {
      final Paint halo = Paint()
        ..color = BrandColors.cyan.withValues(alpha: 0.35)
        ..strokeWidth = math.max(2.0, s * 0.032) * 2.2
        ..strokeCap = StrokeCap.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.03);
      for (int i = 0; i < n; i++) {
        final double h = _amplitudes[i] * s;
        final double x = start + i * step;
        canvas.drawLine(Offset(x, centerY - h / 2), Offset(x, centerY + h / 2), halo);
      }
    }
    for (int i = 0; i < n; i++) {
      final double h = _amplitudes[i] * s;
      final double x = start + i * step;
      canvas.drawLine(Offset(x, centerY - h / 2), Offset(x, centerY + h / 2), bar);
    }
  }

  @override
  bool shouldRepaint(covariant BrandLogoPainter old) => old.glow != glow;
}

/// 品牌字标：中文名 + 科技感字距的英文名。
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({
    super.key,
    this.color = Colors.white,
    this.fontSize = 20,
    this.showLatin = true,
  });

  final Color color;
  final double fontSize;
  final bool showLatin;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          '音屿',
          style: TextStyle(
            color: color,
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            letterSpacing: 2,
          ),
        ),
        if (showLatin) ...<Widget>[
          SizedBox(width: fontSize * 0.4),
          Text(
            'TONEISLE',
            style: TextStyle(
              color: color.withValues(alpha: 0.78),
              fontSize: fontSize * 0.45,
              fontWeight: FontWeight.w600,
              letterSpacing: fontSize * 0.16,
            ),
          ),
        ],
      ],
    );
  }
}
