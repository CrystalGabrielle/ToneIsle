import 'audio_source.dart';
import 'mix_clip.dart';
import 'trim_range.dart';

/// 多轨工程中的一条音轨（PRD §14、§14.6）。
///
/// 一条音轨包含多个可独立编辑的 [clips]，共享同一份源音频与轨级推子/静音；
/// 片段在时间轴上的位置由各自的 offsetMs 决定，源内取用区间与位置互不耦合。
/// 构造函数同时兼容旧版「一轨一片段」参数，便于草稿迁移与既有调用方平滑升级。
class MixTrack {
  const MixTrack._({
    required this.id,
    required this.source,
    required this.clips,
    this.gainDb = 0,
    this.muted = false,
  });

  factory MixTrack({
    required String id,
    required AudioSource source,
    List<MixClip> clips = const <MixClip>[],
    int offsetMs = 0,
    TrimRange? trim,
    double gainDb = 0,
    bool muted = false,
    int fadeInMs = 0,
    int fadeOutMs = 0,
  }) {
    final TrimRange range = (trim ?? TrimRange.full(source.durationMs))
        .clamp(durationMs: source.durationMs);
    final List<MixClip> resolved = clips.isNotEmpty
        ? List<MixClip>.unmodifiable(clips)
        : List<MixClip>.unmodifiable(<MixClip>[
            MixClip(
              id: '${id}_c0',
              sourceStartMs: range.startMs,
              sourceEndMs: range.endMs,
              offsetMs: offsetMs,
              fadeInMs: fadeInMs,
              fadeOutMs: fadeOutMs,
            ).clampTo(source.durationMs),
          ]);
    return MixTrack._(id: id, source: source, clips: resolved, gainDb: gainDb, muted: muted);
  }

  final String id;
  final AudioSource source;
  /// 该轨的全部片段，按 offsetMs 升序维护（同一轨内允许并排多个片段）。
  final List<MixClip> clips;
  /// 轨级推子（与片段增益叠加）。
  final double gainDb;
  /// 轨级静音（覆盖该轨全部片段）。
  final bool muted;

  /// 该轨在合成时间轴上的结束点。
  /// 片段裁剪所用的源时长：自带源文件时用它自己的，否则用音轨源。
  int mediaBound(MixClip clip) => clip.mediaDurationMs ?? source.durationMs;

  int get endMs {
    int result = 0;
    for (final MixClip clip in clips) {
      if (clip.endMs > result) result = clip.endMs;
    }
    return result;
  }

  // ---- 兼容旧版「一轨一片段」的读取口 ----
  int get offsetMs => clips.isEmpty ? 0 : clips.first.offsetMs;
  TrimRange get trim => clips.isEmpty
      ? TrimRange.full(source.durationMs)
      : TrimRange(startMs: clips.first.sourceStartMs, endMs: clips.first.sourceEndMs);
  int get fadeInMs => clips.isEmpty ? 0 : clips.first.fadeInMs;
  int get fadeOutMs => clips.isEmpty ? 0 : clips.first.fadeOutMs;

  MixTrack copyWith({
    List<MixClip>? clips,
    double? gainDb,
    bool? muted,
    // 以下参数作用于首个片段，兼容旧版调用。
    int? offsetMs,
    TrimRange? trim,
    int? fadeInMs,
    int? fadeOutMs,
  }) {
    List<MixClip> next = clips ?? this.clips;
    if (offsetMs != null || trim != null || fadeInMs != null || fadeOutMs != null) {
      if (next.isEmpty) return this;
      final List<MixClip> edited = List<MixClip>.of(next);
      edited[0] = edited.first
          .copyWith(
            offsetMs: offsetMs,
            sourceStartMs: trim?.startMs,
            sourceEndMs: trim?.endMs,
            fadeInMs: fadeInMs,
            fadeOutMs: fadeOutMs,
          )
          .clampTo(source.durationMs);
      next = List<MixClip>.unmodifiable(edited);
    }
    return MixTrack._(
      id: id,
      source: source,
      clips: next,
      gainDb: gainDb ?? this.gainDb,
      muted: muted ?? this.muted,
    );
  }

  /// 原生混音渲染的结构化参数（ExportSpec.tracks 的元素）。
  /// 保留旧版扁平字段以兼容降级，原生侧优先读取 [clips]。
  Map<String, Object?> toExportMap() => <String, Object?>{
        'uri': source.uri,
        'startMs': trim.startMs,
        'endMs': trim.endMs,
        'offsetMs': offsetMs,
        'gainDb': gainDb,
        'muted': muted,
        'fadeInMs': fadeInMs,
        'fadeOutMs': fadeOutMs,
        'clips': clips.map((MixClip c) => c.toExportMap()).toList(),
      };

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'source': <String, Object?>{
          'uri': source.uri,
          'displayName': source.displayName,
          'durationMs': source.durationMs,
          'sampleRate': source.sampleRate,
          'channels': source.channels,
          'codec': source.codec.name,
          'sizeBytes': source.sizeBytes,
          'bitrateKbps': source.bitrateKbps,
        },
        'gainDb': gainDb,
        'muted': muted,
        'clips': clips.map((MixClip c) => c.toJson()).toList(),
      };

  /// 单条草稿损坏时返回 null，不影响其它音轨（PRD §7.1 边界输入）。
  /// 兼容 schemaVersion 1 的扁平字段草稿：迁移为「单片段音轨」。
  static MixTrack? fromJson(Map<String, Object?> json) {
    try {
      final Map<String, Object?> src = Map<String, Object?>.from(json['source'] as Map);
      final AudioSource source = AudioSource(
        uri: src['uri']?.toString() ?? '',
        displayName: src['displayName']?.toString() ?? '未命名音频',
        durationMs: (src['durationMs'] as num?)?.toInt() ?? 0,
        sampleRate: (src['sampleRate'] as num?)?.toInt() ?? 44100,
        channels: (src['channels'] as num?)?.toInt() ?? 2,
        codec: AudioCodec.values.firstWhere(
          (AudioCodec c) => c.name == src['codec'],
          orElse: () => AudioCodec.unknown,
        ),
        sizeBytes: (src['sizeBytes'] as num?)?.toInt() ?? 0,
        bitrateKbps: (src['bitrateKbps'] as num?)?.toInt() ?? 0,
      );
      if (source.uri.isEmpty || source.durationMs < TrimRange.minLengthMs) return null;
      final String id = json['id']?.toString() ?? '';
      if (id.isEmpty) return null;

      final List<MixClip> clips = <MixClip>[];
      final List<dynamic> rawClips = (json['clips'] as List<dynamic>?) ?? <dynamic>[];
      for (final dynamic e in rawClips) {
        if (e is! Map) continue;
        final MixClip? clip = MixClip.fromJson(Map<String, Object?>.from(e));
        if (clip != null) clips.add(clip.clampTo(clip.mediaDurationMs ?? source.durationMs));
        if (clips.length >= 64) break;
      }
      if (clips.isEmpty) {
        // schemaVersion 1：trim / offsetMs / fadeInMs / fadeOutMs 在音轨上。
        final Map<String, Object?> r = json['trim'] is Map
            ? Map<String, Object?>.from(json['trim'] as Map)
            : <String, Object?>{};
        final TrimRange legacy = TrimRange(
          startMs: (r['startMs'] as num?)?.toInt() ?? 0,
          endMs: (r['endMs'] as num?)?.toInt() ?? source.durationMs,
        ).clamp(durationMs: source.durationMs);
        clips.add(MixClip(
          id: '${id}_c0',
          sourceStartMs: legacy.startMs,
          sourceEndMs: legacy.endMs,
          offsetMs: ((json['offsetMs'] as num?)?.toInt() ?? 0).clamp(0, 1 << 31),
          fadeInMs: ((json['fadeInMs'] as num?)?.toInt() ?? 0).clamp(0, 300000),
          fadeOutMs: ((json['fadeOutMs'] as num?)?.toInt() ?? 0).clamp(0, 300000),
        ).clampTo(source.durationMs));
      }
      return MixTrack._(
        id: id,
        source: source,
        clips: List<MixClip>.unmodifiable(clips),
        gainDb: ((json['gainDb'] as num?) ?? 0).toDouble().clamp(-60, 24).toDouble(),
        muted: json['muted'] as bool? ?? false,
      );
    } on Object {
      return null;
    }
  }
}
