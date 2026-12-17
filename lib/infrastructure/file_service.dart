import 'package:flutter/services.dart';

/// SAF 文件服务（PRD §5.2 / §8.5）：导入、另存为、可用空间、系统分享。
class PickedFile {
  const PickedFile({required this.uri, required this.displayName, required this.sizeBytes});

  final String uri;
  final String displayName;
  final int sizeBytes;
}

class BackupRecord {
  const BackupRecord({
    required this.projectId,
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.createdAtMs,
    this.uri,
  });

  final String projectId;
  final String path;
  final String name;
  final int sizeBytes;
  final int createdAtMs;
  final String? uri;
}

class NativeFileService {
  const NativeFileService();

  static const MethodChannel _channel = MethodChannel('com.toneisle/files');

  /// ACTION_OPEN_DOCUMENT；用户取消返回 null。
  Future<PickedFile?> pickAudio() async {
    final Map<Object?, Object?>? result =
        await _channel.invokeMapMethod<Object?, Object?>('pickAudio');
    if (result == null) return null;
    return PickedFile(
      uri: result['uri']?.toString() ?? '',
      displayName: result['displayName']?.toString() ?? '未命名音频',
      sizeBytes: ((result['sizeBytes'] as num?) ?? 0).toInt(),
    );
  }

  /// 多轨入口用的多选 ACTION_OPEN_DOCUMENT；用户取消返回空列表。
  /// 原生侧统一返回 List<Map>，单选时也返回单元素列表。
  Future<List<PickedFile>> pickAudioFiles() async {
    final List<Object?>? result =
        await _channel.invokeListMethod<Object?>('pickAudioFiles');
    if (result == null) return const <PickedFile>[];
    return result
        .whereType<Map<Object?, Object?>>()
        .map((Map<Object?, Object?> e) => PickedFile(
              uri: e['uri']?.toString() ?? '',
              displayName: e['displayName']?.toString() ?? '未命名音频',
              sizeBytes: ((e['sizeBytes'] as num?) ?? 0).toInt(),
            ))
        .where((PickedFile f) => f.uri.isNotEmpty)
        .toList();
  }

  /// ACTION_CREATE_DOCUMENT；用户取消返回 null。绝不静默覆盖其他文件。
  Future<String?> createDocument({required String fileName, required String mime}) async {
    // 原生 onActivityResult 对 pickAudio / createDocument 统一返回
    // {uri, displayName, sizeBytes}，必须按 Map 解析，否则 "invokeMethod<String>"
    // 会抛类型转换异常，导致另存为链路静默中断（真机 15:02:26 复现）。
    final Map<Object?, Object?>? result =
        await _channel.invokeMapMethod<Object?, Object?>('createDocument', <String, Object?>{
      'fileName': fileName,
      'mime': mime,
    });
    final String uri = result?['uri']?.toString() ?? '';
    return uri.isEmpty ? null : uri;
  }

  /// 把应用私有目录的文件（内置录音）另存到用户选择的位置，返回 SAF URI。
  /// 与 createDocument 一样返回 Map，必须按 Map 解析。
  Future<String?> saveFile({
    required String path,
    required String fileName,
    required String mime,
  }) async {
    final Map<Object?, Object?>? result =
        await _channel.invokeMapMethod<Object?, Object?>('saveFile', <String, Object?>{
      'path': path,
      'fileName': fileName,
      'mime': mime,
    });
    final String uri = result?['uri']?.toString() ?? '';
    return uri.isEmpty ? null : uri;
  }

  /// 其他 App 通过 ACTION_SEND 分享进来的音频（无分享时返回 null）。
  Future<Map<String, String>?> getSharedAudio() async {
    final Map<Object?, Object?>? result =
        await _channel.invokeMapMethod<Object?, Object?>('getSharedAudio');
    if (result == null || result['uri'] == null) return null;
    return <String, String>{
      'uri': result['uri'].toString(),
      'displayName': result['displayName']?.toString() ?? '分享的音频',
    };
  }

  Future<int> freeBytes() async {
    return (await _channel.invokeMethod<num>('freeBytes') ?? 0).toInt();
  }

  Future<List<BackupRecord>> listBackups() async {
    final List<dynamic>? result = await _channel.invokeListMethod<dynamic>('listBackups');
    return (result ?? <dynamic>[])
        .whereType<Map<Object?, Object?>>()
        .map((Map<Object?, Object?> m) => BackupRecord(
              projectId: m['projectId']?.toString() ?? '',
              path: m['path']?.toString() ?? '',
              name: m['name']?.toString() ?? '',
              sizeBytes: ((m['sizeBytes'] as num?) ?? 0).toInt(),
              createdAtMs: ((m['createdAtMs'] as num?) ?? 0).toInt(),
              uri: m['uri']?.toString(),
            ))
        .toList();
  }

  Future<bool> deleteBackup(String path) async {
    return await _channel.invokeMethod<bool>('deleteBackup', <String, Object?>{'path': path}) ?? false;
  }

  Future<bool> restoreBackup(String projectId) async {
    return await _channel.invokeMethod<bool>('restoreBackup', <String, Object?>{'projectId': projectId}) ?? false;
  }

  Future<bool> share({required String uri, required String mime}) async {
    return await _channel.invokeMethod<bool>('share', <String, Object?>{
          'uri': uri,
          'mime': mime,
        }) ??
        false;
  }
}
