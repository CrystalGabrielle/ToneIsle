import 'mix_track.dart';

/// 一次多轨合成会话（PRD §14）。只保存 URI 引用与编辑参数，不复制音频数据。
class MixProject {
  const MixProject({
    required this.id,
    this.tracks = const <MixTrack>[],
    this.updatedAtMs = 0,
    this.dirty = false,
  });

  static const int schemaVersion = 2;
  /// 允许同时编辑的音轨上限；防止无限制多输入拖垮编码器。
  static const int maxTracks = 8;
  /// 混音输入链上限：与原生 filter_complex 的 amix 输入上限一致。
  static const int maxClips = 32;

  final String id;
  final List<MixTrack> tracks;
  final int updatedAtMs;
  final bool dirty;

  /// 合成结果时长 = 所有片段中最靠后的结束点。
  int get outputDurationMs {
    int result = 0;
    for (final MixTrack t in tracks) {
      if (t.endMs > result) result = t.endMs;
    }
    return result;
  }

  int get clipCount => tracks.fold<int>(0, (int sum, MixTrack t) => sum + t.clips.length);

  List<Map<String, Object?>> toExportTracks() =>
      tracks.map((MixTrack t) => t.toExportMap()).toList();

  MixProject copyWith({
    List<MixTrack>? tracks,
    int? updatedAtMs,
    bool? dirty,
  }) {
    return MixProject(
      id: id,
      tracks: tracks ?? this.tracks,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      dirty: dirty ?? this.dirty,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': schemaVersion,
        'id': id,
        'tracks': tracks.map((MixTrack t) => t.toJson()).toList(),
        'updatedAtMs': updatedAtMs,
        'dirty': dirty,
      };

  /// 版本不兼容或草稿损坏时返回 null，绝不抛异常。
  static MixProject? fromJson(Map<String, Object?> json) {
    try {
      final int version = (json['schemaVersion'] as num?)?.toInt() ?? 0;
      if (version > schemaVersion) return null;
      final List<dynamic> raw = (json['tracks'] as List<dynamic>?) ?? <dynamic>[];
      final List<MixTrack> tracks = <MixTrack>[];
      for (final dynamic e in raw) {
        if (e is! Map) continue;
        final MixTrack? track = MixTrack.fromJson(Map<String, Object?>.from(e));
        if (track != null && track.id.isNotEmpty) tracks.add(track);
        if (tracks.length >= maxTracks) break;
      }
      return MixProject(
        id: json['id']?.toString() ?? '',
        tracks: List<MixTrack>.unmodifiable(tracks),
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
        dirty: json['dirty'] as bool? ?? false,
      );
    } on Object {
      return null;
    }
  }
}
