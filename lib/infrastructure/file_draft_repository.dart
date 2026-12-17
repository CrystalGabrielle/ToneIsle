import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/audio_project.dart';
import 'draft_repository.dart';

/// 基于应用私有目录的 JSON 草稿仓库（PRD §5.2.3 / §8.5）。
/// 只存 URI 引用与编辑指令，不存音频数据；schemaVersion 保证向后兼容。
class FileDraftRepository implements DraftRepository {
  FileDraftRepository();

  Future<Directory> _dir() async {
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory dir = Directory('${base.path}/drafts');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  File _file(Directory dir, String id) => File('${dir.path}/$id.json');

  @override
  Future<void> save(AudioProject project) async {
    final Directory dir = await _dir();
    await _file(dir, project.id).writeAsString(jsonEncode(project.toJson()));
  }

  @override
  Future<AudioProject?> load(String id) async {
    try {
      final File file = _file(await _dir(), id);
      if (!await file.exists()) return null;
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      return AudioProject.fromJson(Map<String, Object?>.from(decoded));
    } on Object {
      // 草稿损坏不影响主流程，直接忽略该条。
      return null;
    }
  }

  @override
  Future<List<AudioProject>> recent() async {
    try {
      final Directory dir = await _dir();
      final List<AudioProject> result = <AudioProject>[];
      await for (final FileSystemEntity entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          final Object? decoded = jsonDecode(await entity.readAsString());
          if (decoded is! Map) continue;
          final AudioProject? project = AudioProject.fromJson(Map<String, Object?>.from(decoded));
          if (project != null) result.add(project);
        } on Object {
          continue;
        }
      }
      result.sort((AudioProject a, AudioProject b) => b.updatedAtMs.compareTo(a.updatedAtMs));
      return result;
    } on Object {
      return <AudioProject>[];
    }
  }

  @override
  Future<void> remove(String id) async {
    try {
      final File file = _file(await _dir(), id);
      if (await file.exists()) await file.delete();
    } on Object {
      // 删除失败不阻塞 UI。
    }
  }
}
