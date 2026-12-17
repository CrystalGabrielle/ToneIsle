import 'package:flutter/services.dart';

/// 应用私有目录里的一段录音（内置录音产物，PRD F-14）。
class RecordingFile {
  const RecordingFile({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.createdAtMs,
    this.durationMs = 0,
  });

  final String path;
  final String name;
  final int sizeBytes;
  final int createdAtMs;
  final int durationMs;

  factory RecordingFile.fromMap(Map<Object?, Object?> map) => RecordingFile(
        path: map['path']?.toString() ?? '',
        name: map['name']?.toString() ?? '录音',
        sizeBytes: ((map['sizeBytes'] as num?) ?? 0).toInt(),
        createdAtMs: ((map['createdAtMs'] as num?) ?? 0).toInt(),
        durationMs: ((map['durationMs'] as num?) ?? 0).toInt(),
      );
}

/// com.toneisle/recorder 通道：录音生命周期、电平、清单与文件管理。
/// 所有异常交给 UI 转成中文提示，绝不静默失败。
class RecorderService {
  const RecorderService();

  static const MethodChannel _channel = MethodChannel('com.toneisle/recorder');

  Future<RecordingFile?> start() async {
    final Map<Object?, Object?>? result =
        await _channel.invokeMapMethod<Object?, Object?>('start');
    return result == null ? null : RecordingFile.fromMap(result);
  }

  Future<bool> pause() async =>
      await _channel.invokeMethod<bool>('pause') ?? false;

  Future<bool> resume() async =>
      await _channel.invokeMethod<bool>('resume') ?? false;

  Future<RecordingFile?> stop() async {
    final Map<Object?, Object?>? result =
        await _channel.invokeMapMethod<Object?, Object?>('stop');
    return result == null ? null : RecordingFile.fromMap(result);
  }

  Future<bool> discard() async =>
      await _channel.invokeMethod<bool>('discard') ?? false;

  /// 归一化电平 0–1，约 100ms 采样一次即可驱动 UI 动画。
  Future<double> amplitude() async =>
      (await _channel.invokeMethod<num>('amplitude') ?? 0).toDouble();

  Future<int> elapsedMs() async =>
      (await _channel.invokeMethod<num>('elapsedMs') ?? 0).toInt();

  Future<bool> isRecording() async =>
      await _channel.invokeMethod<bool>('isRecording') ?? false;

  Future<List<RecordingFile>> list() async {
    final List<dynamic>? result = await _channel.invokeListMethod<dynamic>('list');
    return (result ?? <dynamic>[])
        .whereType<Map<Object?, Object?>>()
        .map(RecordingFile.fromMap)
        .where((RecordingFile f) => f.path.isNotEmpty)
        .toList();
  }

  Future<bool> delete(String path) async =>
      await _channel.invokeMethod<bool>('delete', <String, Object?>{'path': path}) ?? false;

  Future<RecordingFile?> rename(String path, String name) async {
    final Map<Object?, Object?>? result = await _channel
        .invokeMapMethod<Object?, Object?>('rename', <String, Object?>{'path': path, 'name': name});
    return result == null ? null : RecordingFile.fromMap(result);
  }
}
