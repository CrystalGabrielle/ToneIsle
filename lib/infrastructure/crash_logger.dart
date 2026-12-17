import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 本地崩溃/异常日志（PRD §7.1）。仅写应用私有目录，不联网、不上传音频。
class CrashLogger {
  CrashLogger._();

  static Future<void> install() async {
    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      unawaited(write('FLUTTER', details.exceptionAsString(), details.stack?.toString()));
    };
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      unawaited(write('DART', error.toString(), stack.toString()));
      return true;
    };
  }

  static Future<File> _file() async {
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory dir = Directory('${base.path}/logs');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/crash.log');
  }

  static Future<void> write(String tag, String error, String? stack) async {
    try {
      final File file = await _file();
      final String entry = '[${DateTime.now().toIso8601String()}] $tag $error\n${stack ?? ''}\n';
      await file.writeAsString(entry, mode: FileMode.append);
    } on Object {
      // 日志失败绝不影响主流程。
    }
  }

  static Future<String> read() async {
    try {
      final File file = await _file();
      if (!await file.exists()) return '';
      final String content = await file.readAsString();
      return content.length > 8000 ? content.substring(content.length - 8000) : content;
    } on Object {
      return '';
    }
  }

  static Future<void> clear() async {
    try {
      final File file = await _file();
      if (await file.exists()) await file.writeAsString('');
    } on Object {
      // 忽略。
    }
  }
}
