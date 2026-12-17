import 'dart:math' as math;

import 'trim_range.dart';

/// 导出格式（PRD §5.1.2 格式矩阵）。
enum ExportFormat { mp3, aac, wav }

extension ExportFormatX on ExportFormat {
  String get label => switch (this) {
        ExportFormat.mp3 => 'MP3',
        ExportFormat.aac => 'AAC / M4A',
        ExportFormat.wav => 'WAV',
      };
  String get extension => switch (this) {
        ExportFormat.mp3 => 'mp3',
        ExportFormat.aac => 'm4a',
        ExportFormat.wav => 'wav',
      };
  String get mime => switch (this) {
        ExportFormat.mp3 => 'audio/mpeg',
        ExportFormat.aac => 'audio/mp4',
        ExportFormat.wav => 'audio/wav',
      };
  bool get supportsBitrate => this != ExportFormat.wav;
}

/// 写回策略（PRD §5.2）：另存为默认，覆盖源文件需二次确认并生成备份。
enum WriteStrategy { saveAs, overwrite }

class ExportSpec {
  const ExportSpec({
    required this.projectId,
    required this.range,
    required this.format,
    required this.bitrateKbps,
    required this.strategy,
    required this.durationMs,
    this.fileName = '',
    this.sourceUri = '',
    this.targetUri,
    this.sampleRate = 0,
    this.channels = 0,
    this.speed = 1,
    this.commands = const <Map<String, Object?>>[],
    this.segments = const <Map<String, Object?>>[],
    this.tracks = const <Map<String, Object?>>[],
  });

  final String projectId;
  final TrimRange range;
  final ExportFormat format;
  final int bitrateKbps;
  final WriteStrategy strategy;
  final int durationMs;
  final String fileName;
  /// 输入音频的 SAF URI（FFmpeg 读取用），与写回目标分离。
  final String sourceUri;
  final String? targetUri;
  /// 0 表示保持源文件参数。
  final int sampleRate;
  final int channels;
  /// 导出播放速度（atempo，0.5–2.0）；1.0 为原速，仅影响导出结果。
  final double speed;
  /// 结构化编辑命令：{'type': ..., 'params': {...}}，原生按序生成滤镜链。
  final List<Map<String, Object?>> commands;
  /// 由 EditTimeline 解析出的保留片段（源时间轴，ms）。
  final List<Map<String, Object?>> segments;
  /// 多轨合成的音轨参数（PRD §14）。非空时导出走 filter_complex 混音分支。
  final List<Map<String, Object?>> tracks;

  /// 多轨合成的输出时长：最靠后片段的结束点，不受单轨选区与变速影响。
  int get mixDurationMs {
    int result = 0;
    for (final Map<String, Object?> t in tracks) {
      final List<Object?> clips = (t['clips'] as List<Object?>?) ?? const <Object?>[];
      if (clips.isEmpty) {
        final int offset = (t['offsetMs'] as num?)?.toInt() ?? 0;
        final int start = (t['startMs'] as num?)?.toInt() ?? 0;
        final int end = (t['endMs'] as num?)?.toInt() ?? 0;
        result = math.max(result, offset + (end - start));
        continue;
      }
      for (final Object? raw in clips) {
        if (raw is! Map) continue;
        final int offset = (raw['offsetMs'] as num?)?.toInt() ?? 0;
        final int start = (raw['startMs'] as num?)?.toInt() ?? 0;
        final int end = (raw['endMs'] as num?)?.toInt() ?? 0;
        result = math.max(result, offset + (end - start));
      }
    }
    return result;
  }

  /// 展开后的片段总数（含静音片段，用于混音输入链上限校验）。
  int get mixClipCount {
    int total = 0;
    for (final Map<String, Object?> t in tracks) {
      final List<Object?> clips = (t['clips'] as List<Object?>?) ?? const <Object?>[];
      total += clips.isEmpty ? 1 : clips.length;
    }
    return total;
  }

  int get outputDurationMs {
    if (tracks.isNotEmpty) return mixDurationMs;
    final int base = segments.isEmpty
        ? range.lengthMs
        : segments.fold<int>(0, (int sum, Map<String, Object?> s) {
            final int start = (s['startMs'] as num?)?.toInt() ?? 0;
            final int end = (s['endMs'] as num?)?.toInt() ?? 0;
            return sum + (end - start);
          });
    final double factor = speed <= 0 ? 1 : speed;
    return (base / factor).round();
  }

  /// 预估大小：有损按码率，WAV 按 44.1kHz/16bit/立体声估算。
  int estimateSizeBytes() {
    final double seconds = outputDurationMs / 1000;
    if (!format.supportsBitrate) {
      return (seconds * (sampleRate == 0 ? 44100 : sampleRate) * 16 / 8 * (channels == 1 ? 1 : 2)).round();
    }
    return (seconds * bitrateKbps * 1000 / 8).round();
  }

  /// 导出前统一校验，返回可读的中文错误；null 表示通过。
  String? validate({required int freeBytes}) {
    if (tracks.isEmpty && !range.isValid(durationMs: durationMs)) {
      return '选区无效，请重新选择导出范围';
    }
    if (tracks.isNotEmpty && tracks.length > 8) return '最多支持 8 条音轨同时合成';
    if (tracks.isNotEmpty && mixClipCount > 32) return '片段过多（上限 32），请先合并或删除部分片段';
    if (outputDurationMs < 100) {
      return tracks.isEmpty ? '选区内容已全部被删除，请调整选区或撤销编辑' : '请先添加音轨';
    }
    if (strategy == WriteStrategy.saveAs && fileName.trim().isEmpty) return '请填写导出文件名';
    if (strategy == WriteStrategy.saveAs && !fileName.endsWith('.${format.extension}')) {
      return '文件名后缀需为 .${format.extension}';
    }
    if (format.supportsBitrate && (bitrateKbps < 64 || bitrateKbps > 320)) {
      return '码率需在 64–320 kbps 之间';
    }
    if (speed < 0.5 || speed > 2) return '播放速度需在 0.5×–2.0× 之间';
    if (estimateSizeBytes() > freeBytes) return '存储空间不足，请清理空间或换用更低码率';
    return null;
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'projectId': projectId,
        'startMs': range.startMs,
        'endMs': range.endMs,
        'format': format.name,
        'bitrateKbps': bitrateKbps,
        'strategy': strategy.name,
        'fileName': fileName,
        'sourceUri': sourceUri,
        'targetUri': targetUri,
        'sampleRate': sampleRate,
        'channels': channels,
        'speed': speed,
        'commands': commands,
        'segments': segments,
        'tracks': tracks,
      };
}
