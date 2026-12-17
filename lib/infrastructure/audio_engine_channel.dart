import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../domain/audio_source.dart';
import '../domain/export_spec.dart';
import '../domain/trim_range.dart';
import '../utils/engine_errors.dart' show EngineException;

enum AudioEngineEventType {
  peaksProgress,
  playhead,
  exportProgress,
  exportDone,
  exportError,
}

class AudioEngineEvent {
  const AudioEngineEvent(
    this.type, {
    this.progress = 0,
    this.playheadMs = 0,
    this.message = '',
    this.taskId = '',
    this.uri = '',
  });

  final AudioEngineEventType type;
  final double progress;
  final int playheadMs;
  final String message;
  final String taskId;
  final String uri;
}

/// 音频引擎抽象（PRD §8.3）。Dart 层只做 UI 与指令编排，
/// 解码/峰值/编码/播放/SAF 写回全部在 Android 原生层。
abstract interface class AudioEngine {
  Future<AudioSource> probe(String uri);
  Future<List<double>> peaks(String uri, int bucketCount, TrimRange range);
  Future<String> export(ExportSpec spec);
  /// 多轨试听：先渲染成私有目录临时音频，返回可播放的本地路径。
  Future<String> mixPreview(ExportSpec spec);
  Stream<AudioEngineEvent> get events;
  Future<void> cancel(String taskId);
  Future<void> play({
    required String uri,
    required int startMs,
    required int endMs,
    double rate = 1,
    bool abLoop = false,
  });
  Future<void> pause();
  Future<void> seek(int ms);
  Future<void> writeBack({
    required String targetUri,
    required String tempPath,
    required bool overwrite,
  });
  Future<void> restoreBackup(String projectId);
  void dispose();
}

/// M1 起使用的真实实现：对应 MainActivity 中的 MethodChannel / EventChannel。
class NativeAudioEngine implements AudioEngine {
  NativeAudioEngine();

  static const MethodChannel _channel = MethodChannel('com.toneisle/audio');
  static const EventChannel _eventChannel = EventChannel('com.toneisle/events');

  late final Stream<AudioEngineEvent> _events = _eventChannel
      .receiveBroadcastStream()
      .map<AudioEngineEvent?>(_parseEvent)
      .where((AudioEngineEvent? e) => e != null)
      .map<AudioEngineEvent>((AudioEngineEvent? e) => e!);

  /// 未知事件类型直接丢弃，避免误改导出状态（PRD §7.1 边界输入）。
  static AudioEngineEvent? _parseEvent(dynamic raw) {
    if (raw is! Map) return null;
    final Map<Object?, Object?> map = raw;
    final String type = map['type']?.toString() ?? '';
    AudioEngineEventType? parsed;
    for (final AudioEngineEventType value in AudioEngineEventType.values) {
      if (value.name == type) {
        parsed = value;
        break;
      }
    }
    if (parsed == null) return null;
    return AudioEngineEvent(
      parsed,
      progress: ((map['progress'] as num?) ?? 0).toDouble(),
      playheadMs: ((map['playheadMs'] as num?) ?? 0).toInt(),
      message: map['message']?.toString() ?? '',
      taskId: map['taskId']?.toString() ?? '',
      uri: map['uri']?.toString() ?? '',
    );
  }

  @override
  Stream<AudioEngineEvent> get events => _events;

  @override
  Future<AudioSource> probe(String uri) async {
    final Map<Object?, Object?>? result = await _channel.invokeMapMethod<Object?, Object?>('probe', <String, Object?>{'uri': uri});
    if (result == null) throw PlatformException(code: 'E_CORRUPT_FILE', message: '无法读取音频信息');
    return AudioSource(
      uri: uri,
      displayName: result['displayName']?.toString() ?? '未命名音频',
      durationMs: ((result['durationMs'] as num?) ?? 0).toInt(),
      sampleRate: ((result['sampleRate'] as num?) ?? 44100).toInt(),
      channels: ((result['channels'] as num?) ?? 2).toInt(),
      codec: AudioCodec.values.firstWhere(
        (AudioCodec v) => v.name == result['codec']?.toString(),
        orElse: () => AudioCodec.unknown,
      ),
      sizeBytes: ((result['sizeBytes'] as num?) ?? 0).toInt(),
      bitrateKbps: ((result['bitrateKbps'] as num?) ?? 0).toInt(),
    );
  }

  @override
  Future<List<double>> peaks(String uri, int bucketCount, TrimRange range) async {
    final List<dynamic>? result = await _channel.invokeListMethod<dynamic>('peaks', <String, Object?>{
      'uri': uri,
      'bucketCount': bucketCount,
      'startMs': range.startMs,
      'endMs': range.endMs,
    });
    return (result ?? <dynamic>[]).map<double>((dynamic v) => (v as num).toDouble()).toList();
  }

  @override
  Future<String> export(ExportSpec spec) async {
    // 先订阅完成事件再发起导出，避免极短任务抢先发出事件。
    final Future<AudioEngineEvent> completion = events.firstWhere(
      (AudioEngineEvent e) =>
          e.type == AudioEngineEventType.exportDone ||
          e.type == AudioEngineEventType.exportError,
    );
    await _channel.invokeMethod<String>('export', spec.toMap());
    final AudioEngineEvent event = await completion;
    if (event.type == AudioEngineEventType.exportError) {
      throw EngineException(event.message.isEmpty ? 'E_UNKNOWN' : event.message);
    }
    return event.uri;
  }

  @override
  Future<String> mixPreview(ExportSpec spec) async {
    return await _channel.invokeMethod<String>('mixPreview', spec.toMap()) ?? '';
  }

  @override
  Future<void> cancel(String taskId) async {
    await _channel.invokeMethod<void>('cancel', <String, Object?>{'taskId': taskId});
  }

  @override
  Future<void> play({
    required String uri,
    required int startMs,
    required int endMs,
    double rate = 1,
    bool abLoop = false,
  }) async {
    await _channel.invokeMethod<void>('play', <String, Object?>{
      'uri': uri,
      'startMs': startMs,
      'endMs': endMs,
      'rate': rate,
      'abLoop': abLoop,
    });
  }

  @override
  Future<void> pause() async {
    await _channel.invokeMethod<void>('pause');
  }

  @override
  Future<void> seek(int ms) async {
    await _channel.invokeMethod<void>('seek', <String, Object?>{'ms': ms});
  }

  @override
  Future<void> writeBack({required String targetUri, required String tempPath, required bool overwrite}) async {
    // 原生侧负责：临时文件 → 校验 → 备份 → 原子替换 → 失败回滚（PRD §5.2.2 / §7.1）
    await _channel.invokeMethod<void>('writeBack', <String, Object?>{
      'targetUri': targetUri,
      'tempPath': tempPath,
      'overwrite': overwrite,
    });
  }

  @override
  Future<void> restoreBackup(String projectId) async {
    await _channel.invokeMethod<void>('restoreBackup', <String, Object?>{'projectId': projectId});
  }

  @override
  void dispose() {}
}

/// 骨架演示引擎：确定性伪波形 + 模拟导出进度，保证 UI 可直接运行。
/// M1 替换为 [NativeAudioEngine] 后，Dart 业务层无需改动。
class MockAudioEngine implements AudioEngine {
  MockAudioEngine();

  final StreamController<AudioEngineEvent> _events =
      StreamController<AudioEngineEvent>.broadcast();
  final math.Random _random = math.Random(20261216);
  bool _cancelled = false;

  @override
  Stream<AudioEngineEvent> get events => _events.stream;

  void _emit(AudioEngineEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Future<AudioSource> probe(String uri) async => AudioSource.demo();

  @override
  Future<List<double>> peaks(String uri, int bucketCount, TrimRange range) async {
    // 模拟真实波形包络：低频起伏 + 音节状波动 + 轻微噪声，形状稳定可复现。
    return List<double>.generate(bucketCount, (int i) {
      final double t = i / bucketCount;
      final double envelope = 0.45 + 0.35 * math.sin(t * math.pi * 6 + 0.6).abs();
      final double syllable = 0.35 + 0.45 * math.sin(t * math.pi * 170).abs();
      final double noise = 0.10 * _random.nextDouble();
      return (envelope * syllable + noise).clamp(0.06, 1.0).toDouble();
    });
  }

  @override
  Future<String> export(ExportSpec spec) async {
    _cancelled = false;
    for (int p = 10; p <= 100; p += 10) {
      await Future<void>.delayed(const Duration(milliseconds: 90));
      if (_cancelled) {
        _emit(const AudioEngineEvent(AudioEngineEventType.exportError, message: 'E_CANCELLED'));
        return '';
      }
      _emit(AudioEngineEvent(AudioEngineEventType.exportProgress, progress: p / 100, taskId: 'mock-task'));
    }
    _emit(const AudioEngineEvent(AudioEngineEventType.exportDone, taskId: 'mock-task'));
    return 'content://com.toneisle.demo/export/${spec.fileName}';
  }

  @override
  Future<String> mixPreview(ExportSpec spec) async => '';

  @override
  Future<void> cancel(String taskId) async {
    _cancelled = true;
  }

  @override
  Future<void> play({
    required String uri,
    required int startMs,
    required int endMs,
    double rate = 1,
    bool abLoop = false,
  }) async {
    // 演示实现：无真实播放器。
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(int ms) async {}

  @override
  Future<void> writeBack({required String targetUri, required String tempPath, required bool overwrite}) async {}

  @override
  Future<void> restoreBackup(String projectId) async {}

  @override
  void dispose() {
    unawaited(_events.close());
  }
}
