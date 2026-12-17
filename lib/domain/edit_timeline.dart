import 'edit_command.dart';
import 'trim_range.dart';

/// 波形上的一块音频，和多轨片段一样：源内区间加上时间轴位置。
/// 删除后这块直接不存在，留下空隙，剩余块可以沿时间轴滑动。
class TimelineBlock {
  const TimelineBlock({
    required this.sourceStartMs,
    required this.sourceEndMs,
    required this.offsetMs,
  });

  final int sourceStartMs;
  final int sourceEndMs;
  final int offsetMs;

  int get lengthMs => sourceEndMs - sourceStartMs;
  int get endMs => offsetMs + lengthMs;

  @override
  bool operator ==(Object other) =>
      other is TimelineBlock &&
      other.sourceStartMs == sourceStartMs &&
      other.sourceEndMs == sourceEndMs &&
      other.offsetMs == offsetMs;

  @override
  int get hashCode => Object.hash(sourceStartMs, sourceEndMs, offsetMs);
}

/// 时间轴上的一个保留片段（源音频原始时间坐标，单位 ms）。
class TimelineSegment {
  const TimelineSegment({required this.startMs, required this.endMs});

  final int startMs;
  final int endMs;

  int get lengthMs => endMs - startMs;

  Map<String, Object?> toMap() => <String, Object?>{'startMs': startMs, 'endMs': endMs};

  @override
  String toString() => 'Segment($startMs, $endMs)';

  @override
  bool operator ==(Object other) =>
      other is TimelineSegment && other.startMs == startMs && other.endMs == endMs;

  @override
  int get hashCode => Object.hash(startMs, endMs);
}

/// 把非破坏式编辑指令解析为「保留片段列表」（PRD §5.4 / §8.4）。
///
/// 原生层用 aselect + asetpts 在原始时间轴上选段并拼接，
/// 因此片段坐标始终相对源文件，不需要物理平移。
class EditTimeline {
  EditTimeline._();

  static List<TimelineSegment> resolve({
    required int durationMs,
    required List<EditCommand> commands,
    required TrimRange range,
  }) {
    List<TimelineSegment> segments = <TimelineSegment>[
      TimelineSegment(startMs: 0, endMs: durationMs),
    ];
    for (final EditCommand command in commands) {
      switch (command.type) {
        case EditCommandType.keepRange:
          final int s = _ms(command, 'startMs', 0);
          final int e = _ms(command, 'endMs', durationMs);
          segments = _intersect(segments, s.clamp(0, durationMs).toInt(), e.clamp(0, durationMs).toInt());
        case EditCommandType.deleteRange:
          final int s = _ms(command, 'startMs', 0);
          final int e = _ms(command, 'endMs', 0);
          segments = _subtract(segments, s.clamp(0, durationMs).toInt(), e.clamp(0, durationMs).toInt());
        default:
          break; // split / append / move / copyPaste 暂不改变输出时间轴
      }
      if (segments.isEmpty) break;
    }
    // 导出只输出双滑轴选区内的内容，与编辑结果求交。
    final List<TimelineSegment> result =
        _intersect(segments, range.startMs, range.endMs)
            .where((TimelineSegment s) => s.lengthMs >= TrimRange.minLengthMs)
            .toList();
    return result;
  }

  /// 把保留/删除解析成可绘制、可拖动的音频块。
  /// 删除挖掉相交部分且不把后段前移；保留丢掉圈外的块。
  /// [EditCommandType.move] 把对应源区间的块滑到新的时间位置。
  static List<TimelineBlock> layout({
    required int durationMs,
    required List<EditCommand> commands,
  }) {
    if (durationMs <= 0) return const <TimelineBlock>[];
    List<TimelineBlock> blocks = <TimelineBlock>[
      TimelineBlock(sourceStartMs: 0, sourceEndMs: durationMs, offsetMs: 0),
    ];
    for (final EditCommand command in commands) {
      final int start = _ms(command, 'startMs', 0).clamp(0, durationMs).toInt();
      final int end = _ms(command, 'endMs', durationMs).clamp(0, durationMs).toInt();
      switch (command.type) {
        case EditCommandType.keepRange:
          blocks = _windowBlocks(blocks, start, end);
        case EditCommandType.deleteRange:
          blocks = _punchBlocks(blocks, start, end);
        case EditCommandType.move:
          final int sourceStart = _ms(command, 'sourceStartMs', -1);
          final int sourceEnd = _ms(command, 'sourceEndMs', -1);
          final int offset = _ms(command, 'offsetMs', 0);
          blocks = <TimelineBlock>[
            for (final TimelineBlock block in blocks)
              block.sourceStartMs == sourceStart && block.sourceEndMs == sourceEnd
                  ? TimelineBlock(
                      sourceStartMs: block.sourceStartMs,
                      sourceEndMs: block.sourceEndMs,
                      offsetMs: offset.clamp(0, durationMs).toInt(),
                    )
                  : block,
          ];
        default:
          break;
      }
    }
    return blocks.where((TimelineBlock b) => b.lengthMs > 0).toList();
  }

  static List<TimelineBlock> _punchBlocks(
    List<TimelineBlock> blocks,
    int startMs,
    int endMs,
  ) {
    if (endMs <= startMs) return blocks;
    final List<TimelineBlock> result = <TimelineBlock>[];
    for (final TimelineBlock block in blocks) {
      if (block.endMs <= startMs || block.offsetMs >= endMs) {
        result.add(block);
        continue;
      }
      final int cutL = block.offsetMs > startMs ? block.offsetMs : startMs;
      final int cutR = block.endMs < endMs ? block.endMs : endMs;
      if (cutL - block.offsetMs >= 1) {
        result.add(TimelineBlock(
          sourceStartMs: block.sourceStartMs,
          sourceEndMs: block.sourceStartMs + (cutL - block.offsetMs),
          offsetMs: block.offsetMs,
        ));
      }
      if (block.endMs - cutR >= 1) {
        result.add(TimelineBlock(
          sourceStartMs: block.sourceStartMs + (cutR - block.offsetMs),
          sourceEndMs: block.sourceEndMs,
          offsetMs: cutR,
        ));
      }
    }
    return result;
  }

  static List<TimelineBlock> _windowBlocks(
    List<TimelineBlock> blocks,
    int startMs,
    int endMs,
  ) {
    if (endMs <= startMs) return const <TimelineBlock>[];
    final List<TimelineBlock> result = <TimelineBlock>[];
    for (final TimelineBlock block in blocks) {
      final int a = block.offsetMs > startMs ? block.offsetMs : startMs;
      final int b = block.endMs < endMs ? block.endMs : endMs;
      if (b - a < 1) continue;
      final int skip = a - block.offsetMs;
      result.add(TimelineBlock(
        sourceStartMs: block.sourceStartMs + skip,
        sourceEndMs: block.sourceStartMs + skip + (b - a),
        offsetMs: a,
      ));
    }
    return result;
  }

  static int totalMs(List<TimelineSegment> segments) =>
      segments.fold(0, (int sum, TimelineSegment s) => sum + s.lengthMs);

  /// 某条指令在波形上还应画出来的源时间区间。
  ///
  /// 后面的「保留选区」会丢掉圈外内容，早先的删除/静音不再画到圈外。
  /// 「保留」本身不盖住此前已经删掉的区间，避免两层叠在同一段上。
  static List<TimelineSegment> paintSpans({
    required int durationMs,
    required List<EditCommand> commands,
    required int index,
  }) {
    if (durationMs <= 0 || index < 0 || index >= commands.length) {
      return const <TimelineSegment>[];
    }
    final EditCommand command = commands[index];
    if (command.type != EditCommandType.keepRange &&
        command.type != EditCommandType.deleteRange &&
        command.type != EditCommandType.mute) {
      return const <TimelineSegment>[];
    }
    final int start = _ms(command, 'startMs', 0).clamp(0, durationMs).toInt();
    final int end = _ms(command, 'endMs', 0).clamp(0, durationMs).toInt();
    if (end <= start) return const <TimelineSegment>[];

    List<TimelineSegment> active = <TimelineSegment>[
      TimelineSegment(startMs: 0, endMs: durationMs),
    ];
    for (int i = 0; i < index; i++) {
      active = _applyStructure(active, commands[i], durationMs);
    }
    List<TimelineSegment> spans = _intersect(active, start, end);
    for (int i = index + 1; i < commands.length; i++) {
      final EditCommand later = commands[i];
      final int s = _ms(later, 'startMs', 0).clamp(0, durationMs).toInt();
      final int e = _ms(later, 'endMs', durationMs).clamp(0, durationMs).toInt();
      switch (later.type) {
        case EditCommandType.keepRange:
          spans = _intersect(spans, s, e);
        case EditCommandType.deleteRange:
          if (command.type != EditCommandType.deleteRange) {
            spans = _subtract(spans, s, e);
          }
        default:
          break;
      }
    }
    return spans.where((TimelineSegment s) => s.lengthMs > 0).toList();
  }

  static List<TimelineSegment> _applyStructure(
    List<TimelineSegment> segments,
    EditCommand command,
    int durationMs,
  ) {
    switch (command.type) {
      case EditCommandType.keepRange:
        final int s = _ms(command, 'startMs', 0).clamp(0, durationMs).toInt();
        final int e = _ms(command, 'endMs', durationMs).clamp(0, durationMs).toInt();
        return _intersect(segments, s, e);
      case EditCommandType.deleteRange:
        final int s = _ms(command, 'startMs', 0).clamp(0, durationMs).toInt();
        final int e = _ms(command, 'endMs', 0).clamp(0, durationMs).toInt();
        return _subtract(segments, s, e);
      default:
        return segments;
    }
  }

  static int _ms(EditCommand command, String key, int fallback) =>
      command.params[key]?.toInt() ?? fallback;

  static List<TimelineSegment> _intersect(
    List<TimelineSegment> segments,
    int startMs,
    int endMs,
  ) {
    if (endMs <= startMs) return <TimelineSegment>[];
    final List<TimelineSegment> result = <TimelineSegment>[];
    for (final TimelineSegment s in segments) {
      final int a = s.startMs > startMs ? s.startMs : startMs;
      final int b = s.endMs < endMs ? s.endMs : endMs;
      if (b > a) result.add(TimelineSegment(startMs: a, endMs: b));
    }
    return result;
  }

  static List<TimelineSegment> _subtract(
    List<TimelineSegment> segments,
    int startMs,
    int endMs,
  ) {
    if (endMs <= startMs) return segments;
    final List<TimelineSegment> result = <TimelineSegment>[];
    for (final TimelineSegment s in segments) {
      if (s.endMs <= startMs || s.startMs >= endMs) {
        result.add(s);
        continue;
      }
      if (s.startMs < startMs) result.add(TimelineSegment(startMs: s.startMs, endMs: startMs));
      if (s.endMs > endMs) result.add(TimelineSegment(startMs: endMs, endMs: s.endMs));
    }
    return result;
  }
}
