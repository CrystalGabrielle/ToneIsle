/// 双滑轴选区（PRD §5.3.1）。
///
/// 不变量：0 <= startMs < endMs <= durationMs，且 lengthMs >= [minLengthMs]。
/// 所有修改必须经过 [clamp] / [withStart] / [withEnd] / [shifted]，
/// UI 不允许直接构造非法区间。
class TrimRange {
  const TrimRange({required this.startMs, required this.endMs});

  static const int minLengthMs = 100;

  final int startMs;
  final int endMs;

  int get lengthMs => endMs - startMs;

  bool isValid({required int durationMs}) =>
      startMs >= 0 && endMs <= durationMs && lengthMs >= minLengthMs;

  static TrimRange full(int durationMs) =>
      TrimRange(startMs: 0, endMs: durationMs < 0 ? 0 : durationMs);

  TrimRange clamp({required int durationMs}) {
    if (durationMs < minLengthMs) {
      return TrimRange(startMs: 0, endMs: durationMs < 0 ? 0 : durationMs);
    }
    final int s = startMs.clamp(0, durationMs - minLengthMs).toInt();
    final int e = endMs.clamp(s + minLengthMs, durationMs).toInt();
    return TrimRange(startMs: s, endMs: e);
  }

  TrimRange withStart(int value, {required int durationMs}) {
    final int upper = (endMs - minLengthMs).clamp(0, durationMs).toInt();
    final int s = value.clamp(0, upper).toInt();
    return TrimRange(startMs: s, endMs: endMs).clamp(durationMs: durationMs);
  }

  TrimRange withEnd(int value, {required int durationMs}) {
    final int lower = (startMs + minLengthMs).clamp(0, durationMs).toInt();
    final int e = value.clamp(lower, durationMs).toInt();
    return TrimRange(startMs: startMs, endMs: e).clamp(durationMs: durationMs);
  }

  /// 整体平移选区（保持时长），超出边界自动收敛。
  TrimRange shifted(int deltaMs, {required int durationMs}) {
    final int maxStart = (durationMs - lengthMs).clamp(0, durationMs).toInt();
    final int s = (startMs + deltaMs).clamp(0, maxStart).toInt();
    return TrimRange(startMs: s, endMs: s + lengthMs).clamp(durationMs: durationMs);
  }

  @override
  String toString() => 'TrimRange($startMs, $endMs)';

  @override
  bool operator ==(Object other) =>
      other is TrimRange && other.startMs == startMs && other.endMs == endMs;

  @override
  int get hashCode => Object.hash(startMs, endMs);
}
