import 'trim_range.dart';

/// 多轨时间轴上的一个音频片段（PRD §14.6）。
///
/// 一条音轨可以包含任意多个片段，彼此可独立拖拽、裁剪、分割、复制、静音与加效果，
/// 类似 Audition 的 clip 概念：
/// - [sourceStartMs] / [sourceEndMs]：源音频内部取用区间；
/// - [offsetMs]：该片段在合成时间轴上的起点；
/// - [gainDb] / [muted] / [fadeInMs] / [fadeOutMs]：片段级效果。
class MixClip {
  const MixClip({
    required this.id,
    required this.sourceStartMs,
    required this.sourceEndMs,
    required this.offsetMs,
    this.gainDb = 0,
    this.muted = false,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
    this.sourceUri,
    this.mediaDurationMs,
  });

  static const int minLengthMs = TrimRange.minLengthMs;

  final String id;
  final int sourceStartMs;
  final int sourceEndMs;
  final int offsetMs;
  final double gainDb;
  final bool muted;
  final int fadeInMs;
  final int fadeOutMs;
  /// 片段自己的源文件。为空时使用所在音轨的源。
  final String? sourceUri;
  /// [sourceUri] 对应文件的时长，裁剪时按它收敛，避免被音轨上更短的源截断。
  final int? mediaDurationMs;

  int get lengthMs => sourceEndMs - sourceStartMs;
  int get endMs => offsetMs + lengthMs;

  MixClip copyWith({
    int? sourceStartMs,
    int? sourceEndMs,
    int? offsetMs,
    double? gainDb,
    bool? muted,
    int? fadeInMs,
    int? fadeOutMs,
  }) {
    return MixClip(
      id: id,
      sourceStartMs: sourceStartMs ?? this.sourceStartMs,
      sourceEndMs: sourceEndMs ?? this.sourceEndMs,
      offsetMs: offsetMs ?? this.offsetMs,
      gainDb: gainDb ?? this.gainDb,
      muted: muted ?? this.muted,
      fadeInMs: fadeInMs ?? this.fadeInMs,
      fadeOutMs: fadeOutMs ?? this.fadeOutMs,
      sourceUri: sourceUri,
      mediaDurationMs: mediaDurationMs,
    );
  }

  /// 从当前片段派生一条，沿用同一份源文件。
  MixClip branch({
    required String id,
    int? sourceStartMs,
    int? sourceEndMs,
    int? offsetMs,
    double? gainDb,
    bool? muted,
    int fadeInMs = 0,
    int fadeOutMs = 0,
  }) {
    return MixClip(
      id: id,
      sourceStartMs: sourceStartMs ?? this.sourceStartMs,
      sourceEndMs: sourceEndMs ?? this.sourceEndMs,
      offsetMs: offsetMs ?? this.offsetMs,
      gainDb: gainDb ?? this.gainDb,
      muted: muted ?? this.muted,
      fadeInMs: fadeInMs,
      fadeOutMs: fadeOutMs,
      sourceUri: sourceUri,
      mediaDurationMs: mediaDurationMs,
    );
  }

  /// 所有编辑后统一收敛到合法区间：源内不越界、片段最短 100ms、偏移非负、淡变不超长。
  MixClip clampTo(int durationMs) {
    final int limit = durationMs < 0 ? 0 : durationMs;
    final int s = sourceStartMs.clamp(0, (limit - minLengthMs).clamp(0, limit)).toInt();
    final int e = sourceEndMs.clamp(s + minLengthMs, limit).toInt();
    final int length = e - s;
    return MixClip(
      id: id,
      sourceStartMs: s,
      sourceEndMs: e,
      offsetMs: offsetMs.clamp(0, 1 << 31).toInt(),
      gainDb: gainDb.clamp(-60, 24).toDouble(),
      muted: muted,
      fadeInMs: fadeInMs.clamp(0, length).toInt(),
      fadeOutMs: fadeOutMs.clamp(0, length).toInt(),
      sourceUri: sourceUri,
      mediaDurationMs: mediaDurationMs,
    );
  }

  /// 原生混音链的结构化参数（ExportSpec.tracks[*].clips 的元素）。
  Map<String, Object?> toExportMap() => <String, Object?>{
        'id': id,
        'startMs': sourceStartMs,
        'endMs': sourceEndMs,
        'offsetMs': offsetMs,
        'gainDb': gainDb,
        'muted': muted,
        'fadeInMs': fadeInMs,
        'fadeOutMs': fadeOutMs,
        if (sourceUri != null) 'uri': sourceUri,
      };

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'sourceStartMs': sourceStartMs,
        'sourceEndMs': sourceEndMs,
        'offsetMs': offsetMs,
        'gainDb': gainDb,
        'muted': muted,
        'fadeInMs': fadeInMs,
        'fadeOutMs': fadeOutMs,
        if (sourceUri != null) 'sourceUri': sourceUri,
        if (mediaDurationMs != null) 'mediaDurationMs': mediaDurationMs,
      };

  /// 单条片段损坏时返回 null，不影响其它片段（PRD §7.1 边界输入）。
  static MixClip? fromJson(Map<String, Object?> json) {
    try {
      final String id = json['id']?.toString() ?? '';
      if (id.isEmpty) return null;
      return MixClip(
        id: id,
        sourceStartMs: (json['sourceStartMs'] as num?)?.toInt() ?? 0,
        sourceEndMs: (json['sourceEndMs'] as num?)?.toInt() ?? 0,
        offsetMs: (json['offsetMs'] as num?)?.toInt() ?? 0,
        gainDb: ((json['gainDb'] as num?) ?? 0).toDouble().clamp(-60, 24).toDouble(),
        muted: json['muted'] as bool? ?? false,
        fadeInMs: ((json['fadeInMs'] as num?)?.toInt() ?? 0).clamp(0, 300000),
        fadeOutMs: ((json['fadeOutMs'] as num?)?.toInt() ?? 0).clamp(0, 300000),
        sourceUri: (json['sourceUri']?.toString().isNotEmpty ?? false)
            ? json['sourceUri'].toString()
            : null,
        mediaDurationMs: (json['mediaDurationMs'] as num?)?.toInt(),
      );
    } on Object {
      return null;
    }
  }

  @override
  String toString() => 'MixClip($id, $sourceStartMs-$sourceEndMs @ $offsetMs)';
}
