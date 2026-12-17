import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/mix_project.dart';

/// 多轨工程草稿仓库：编辑过程中自动保存当前工程。
/// 每次进入多轨页会清空这份草稿，不恢复上次内容。
abstract interface class MixDraftRepository {
  Future<MixProject?> load();
  Future<void> save(MixProject project);
  Future<void> clear();
}

class FileMixDraftRepository implements MixDraftRepository {
  const FileMixDraftRepository();

  Future<File> _file() async {
    final Directory base = await getApplicationDocumentsDirectory();
    return File('${base.path}/mix_project.json');
  }

  @override
  Future<MixProject?> load() async {
    try {
      final File file = await _file();
      if (!await file.exists()) return null;
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      return MixProject.fromJson(Map<String, Object?>.from(decoded));
    } on Object {
      return null;
    }
  }

  @override
  Future<void> save(MixProject project) async {
    try {
      await (await _file()).writeAsString(jsonEncode(project.toJson()));
    } on Object {
      // 草稿写失败不打断编辑。
    }
  }

  @override
  Future<void> clear() async {
    try {
      final File file = await _file();
      if (await file.exists()) await file.delete();
    } on Object {
      // 忽略。
    }
  }
}

class InMemoryMixDraftRepository implements MixDraftRepository {
  InMemoryMixDraftRepository([this.value]);

  MixProject? value;

  @override
  Future<MixProject?> load() async => value;

  @override
  Future<void> save(MixProject project) async => value = project;

  @override
  Future<void> clear() async => value = null;
}
