import 'package:flutter/material.dart';

/// 手机横屏（宽而矮）：此时时间轴应横向铺开、工具分栏。
///
/// 平板/桌面或测试窗口的 shortestSide ≥ 600 时保持竖版布局，
/// 避免大屏设备与 widget test 的默认 800×600 视窗被误判为手机横屏。
bool isPhoneLandscape(BuildContext context) {
  final MediaQueryData media = MediaQuery.of(context);
  return media.orientation == Orientation.landscape && media.size.shortestSide < 600;
}
