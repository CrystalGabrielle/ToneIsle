import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:toneisle/app.dart';

void main() {
  testWidgets('首页渲染：品牌、导入入口与格式说明', (WidgetTester tester) async {
    await tester.pumpWidget(const ToneIsleApp());
    // 首页含加载态指示器，不用 pumpAndSettle（会等待无限动画），按帧推进。
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('音屿'), findsOneWidget);
    expect(find.text('开始混音'), findsOneWidget);
    expect(find.text('开始录音'), findsNothing);
    // 格式说明位于列表下方，需要先滚动进视窗才会被 ListView 构建。
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('MP3'), findsWidgets);
  });
}
