import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/app_settings.dart';

/// 设置仓库：抽象便于单测注入内存实现。
abstract interface class SettingsRepository {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

/// 私有目录 JSON 实现；读写异常一律回落默认值，绝不阻塞启动。
class FileSettingsRepository implements SettingsRepository {
  const FileSettingsRepository();

  Future<File> _file() async {
    final Directory base = await getApplicationDocumentsDirectory();
    return File('${base.path}/settings.json');
  }

  @override
  Future<AppSettings> load() async {
    try {
      final File file = await _file();
      if (!await file.exists()) return const AppSettings();
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return const AppSettings();
      return AppSettings.fromJson(Map<String, Object?>.from(decoded));
    } on Object {
      return const AppSettings();
    }
  }

  @override
  Future<void> save(AppSettings settings) async {
    try {
      final File file = await _file();
      await file.writeAsString(jsonEncode(settings.toJson()));
    } on Object {
      // 设置写失败时仍保留本次会话内存态，不抛异常打断交互。
    }
  }
}

class InMemorySettingsRepository implements SettingsRepository {
  InMemorySettingsRepository([this.value = const AppSettings()]);

  AppSettings value;

  @override
  Future<AppSettings> load() async => value;

  @override
  Future<void> save(AppSettings settings) async => value = settings;
}
