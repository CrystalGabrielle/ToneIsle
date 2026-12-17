import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toneisle/infrastructure/gesture_exclusion.dart';
import 'package:toneisle/presentation/widgets/brand_logo.dart';

void main() {
  test('手势排除区贴左右边缘且遵守 200dp 预算', () {
    final List<Map<String, double>> rects = GestureExclusion.buildRects(
      <Rect>[const Rect.fromLTWH(0, 220, 360, 236)],
      360,
    );
    expect(rects.length, 2);
    final Map<String, double> left = rects[0];
    final Map<String, double> right = rects[1];
    expect(left['left'], 0);
    expect(left['right'], GestureExclusion.edgeWidth);
    expect(right['left'], 360 - GestureExclusion.edgeWidth);
    expect(right['right'], 360);
    // 236dp 的时间轴被收敛到 200dp，并以原区域中心为轴。
    expect(left['bottom']! - left['top']!, GestureExclusion.maxBandHeight);
    expect(left['top'], 220 + (236 - 200) / 2);
    expect(right['top'], left['top']);
  });

  test('多个区域共享预算，不产生超出上限的排除区', () {
    final List<Map<String, double>> rects = GestureExclusion.buildRects(
      <Rect>[
        const Rect.fromLTWH(0, 100, 400, 150),
        const Rect.fromLTWH(0, 400, 400, 150),
      ],
      400,
    );
    expect(rects.length, 4);
    expect(rects[0]['bottom']! - rects[0]['top']!, 150.0);
    expect(rects[2]['bottom']! - rects[2]['top']!, 50.0);
    expect(GestureExclusion.buildRects(<Rect>[], 400), isEmpty);
    expect(GestureExclusion.buildRects(<Rect>[const Rect.fromLTWH(0, 0, 10, 10)], 0), isEmpty);
  });

  testWidgets('品牌标识组件可渲染且带语义标签', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Center(child: BrandLogo(size: 64))),
    ));
    expect(find.byType(BrandLogo), findsOneWidget);
    expect(find.bySemanticsLabel('音屿 ToneIsle 品牌标识'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
