/// 时间码与文件大小格式化（PRD §5.3.1：内部单位 ms，UI 显示 mm:ss.mmm）。
library;

String formatTimecode(int ms) {
  final int safe = ms < 0 ? 0 : ms;
  final int hours = safe ~/ 3600000;
  final int minutes = (safe % 3600000) ~/ 60000;
  final int seconds = (safe % 60000) ~/ 1000;
  final int millis = safe % 1000;
  final String mm = minutes.toString().padLeft(2, '0');
  final String ss = seconds.toString().padLeft(2, '0');
  final String mmm = millis.toString().padLeft(3, '0');
  return hours > 0 ? '$hours:$mm:$ss.$mmm' : '$mm:$ss.$mmm';
}

String formatShortTimecode(int ms) {
  final int totalSeconds = (ms < 0 ? 0 : ms) ~/ 1000;
  final int minutes = totalSeconds ~/ 60;
  final int seconds = totalSeconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

/// 支持 `mm:ss.mmm`、`hh:mm:ss.mmm`、`ss.mmm`、`纯毫秒整数`（>= 10000 视为毫秒）。
/// 非法输入返回 null，调用方负责提示，绝不抛异常。
int? parseTimecode(String raw) {
  final String input = raw.trim();
  if (input.isEmpty) return null;
  if (RegExp(r'^\d+$').hasMatch(input)) {
    final int? v = int.tryParse(input);
    return v;
  }
  final List<String> parts = input.split(':');
  if (parts.length > 3) return null;
  try {
    double seconds = 0;
    for (final String part in parts) {
      final double? value = double.tryParse(part);
      if (value == null || value < 0) return null;
      seconds = seconds * 60 + value;
    }
    // 最后一段可能是带小数的秒，也可能是整数毫秒形式的「分:秒」。
    if (parts.length == 1) return (seconds * 1000).round();
    return (seconds * 1000).round();
  } on FormatException {
    return null;
  }
}

String formatFileSize(int bytes) {
  if (bytes <= 0) return '0 B';
  const List<String> units = <String>['B', 'KB', 'MB', 'GB'];
  double value = bytes.toDouble();
  int index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  return '${value.toStringAsFixed(index == 0 ? 0 : 1)} ${units[index]}';
}
