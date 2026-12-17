/// 磁吸（PRD §17.1）：把时间坐标对齐到语义锚点。
///
/// 单轨与多轨共用同一套规则，锚点由各自控制器提供（片段边界、编辑指令
/// 区间、选区边界、播放头、起点/终点），因此「不同音频段自动对齐」在两处
/// 表现一致；关闭吸附后所有坐标原样返回，可自由微调。
library;

/// 在 [anchors] 中找离 [ms] 最近的锚点，命中 [thresholdMs] 内即返回锚点。
///
/// 未命中任何锚点时回落到 [gridMs] 网格（多轨 100ms 时间网格）；
/// [gridMs] <= 0 表示不回落，保留原坐标（单轨播放头/把手用）。
/// [ignore] 用于排除「正在拖动的那个对象自身」，避免吸附到自己而卡住。
int snapTime(
  int ms, {
  required Iterable<int> anchors,
  required int thresholdMs,
  int gridMs = 0,
  int ignore = -1,
  int minMs = 0,
  int maxMs = 1 << 31,
}) {
  if (thresholdMs < 0) return ms.clamp(minMs, maxMs).toInt();
  int best = ms;
  bool hit = false;
  int distance = thresholdMs + 1;
  for (final int anchor in anchors) {
    if (anchor == ignore) continue;
    final int delta = (anchor - ms).abs();
    if (delta <= thresholdMs && delta < distance) {
      distance = delta;
      best = anchor;
      hit = true;
    }
  }
  if (!hit && gridMs > 0) {
    best = (ms / gridMs).round() * gridMs;
  }
  return best.clamp(minMs, maxMs).toInt();
}
