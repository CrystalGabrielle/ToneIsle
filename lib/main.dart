import 'dart:async';

import 'package:flutter/material.dart';

import 'app.dart';
import 'infrastructure/crash_logger.dart';

void main() {
  // 全局兜底（PRD §7.1）：未捕获异常写本地日志，不让 App 白屏/静默崩溃。
  // 注意 binding 初始化与 runApp 必须在同一 Zone，否则 debug 模式报 Zone mismatch。
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      unawaited(CrashLogger.install());
      runApp(const ToneIsleApp());
    },
    (Object error, StackTrace stack) =>
        unawaited(CrashLogger.write('ZONE', error.toString(), stack.toString())),
  );
}
