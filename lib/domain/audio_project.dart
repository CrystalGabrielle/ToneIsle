import 'audio_source.dart';
import 'edit_command.dart';
import 'export_spec.dart';
import 'trim_range.dart';

/// 一次剪辑会话的元数据（不含音频数据，PRD §8.4）。
class AudioProject {
  const AudioProject({
    required this.id,
    required this.source,
    required this.range,
    this.commands = const <EditCommand>[],
    this.exportDefaults = const ExportSpec(
      projectId: '',
      range: TrimRange(startMs: 0, endMs: 1),
      format: ExportFormat.mp3,
      bitrateKbps: 192,
      strategy: WriteStrategy.saveAs,
      durationMs: 1,
    ),
    this.updatedAtMs = 0,
    this.dirty = false,
    this.backupUri,
  });

  static const int schemaVersion = 1;

  final String id;
  final AudioSource source;
  final TrimRange range;
  final List<EditCommand> commands;
  final ExportSpec exportDefaults;
  final int updatedAtMs;
  final bool dirty;
  final String? backupUri;

  AudioProject copyWith({
    TrimRange? range,
    List<EditCommand>? commands,
    bool? dirty,
    String? backupUri,
    bool clearBackup = false,
    int? updatedAtMs,
  }) {
    return AudioProject(
      id: id,
      source: source,
      range: range ?? this.range,
      commands: commands ?? this.commands,
      exportDefaults: exportDefaults,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      dirty: dirty ?? this.dirty,
      backupUri: clearBackup ? null : (backupUri ?? this.backupUri),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': schemaVersion,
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
        'range': <String, Object?>{
          'startMs': range.startMs,
          'endMs': range.endMs,
        },
        'commands': commands
            .map((EditCommand c) => <String, Object?>{
                  'type': c.type.name,
                  'params': c.params,
                })
            .toList(),
        'updatedAtMs': updatedAtMs,
        'dirty': dirty,
        'backupUri': backupUri,
      };

  /// 版本不兼容或草稿损坏时返回 null，绝不抛异常（PRD §7.1 边界输入）。
  static AudioProject? fromJson(Map<String, Object?> json) {
    try {
      final int version = (json['schemaVersion'] as num?)?.toInt() ?? 0;
      if (version > schemaVersion) return null;
      final Map<String, Object?> src = Map<String, Object?>.from(json['source'] as Map);
      final Map<String, Object?> r = Map<String, Object?>.from(json['range'] as Map);
      final List<dynamic> raw = (json['commands'] as List<dynamic>?) ?? <dynamic>[];
      final List<EditCommand> commands = raw
          .map((dynamic e) {
            final Map<String, Object?> m = Map<String, Object?>.from(e as Map);
            return EditCommand(
              type: EditCommandType.values.firstWhere(
                (EditCommandType t) => t.name == m['type'],
                orElse: () => EditCommandType.gain,
              ),
              params: Map<String, num>.from((m['params'] as Map?) ?? <String, num>{}),
            );
          })
          .toList();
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
      if (source.durationMs <= 0 || source.uri.isEmpty) return null;
      return AudioProject(
        id: json['id']?.toString() ?? '',
        source: source,
        range: TrimRange(
          startMs: (r['startMs'] as num?)?.toInt() ?? 0,
          endMs: (r['endMs'] as num?)?.toInt() ?? TrimRange.minLengthMs,
        ),
        commands: commands,
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
        dirty: json['dirty'] as bool? ?? false,
        backupUri: json['backupUri']?.toString(),
      );
    } on Object {
      return null;
    }
  }
}
