import '../domain/export_spec.dart';

/// 导出命名规则（PRD §5.3.2）：`源名_剪辑_yyyyMMdd_HHmm.ext`
String buildExportFileName(String sourceDisplayName, ExportFormat format, DateTime now) {
  final String base = sourceDisplayName.contains('.')
      ? sourceDisplayName.substring(0, sourceDisplayName.lastIndexOf('.'))
      : sourceDisplayName;
  final String clean = base.trim().isEmpty ? '音频' : base.trim();
  final String stamp = '${now.year}${_two(now.month)}${_two(now.day)}_${_two(now.hour)}${_two(now.minute)}';
  return '${clean}_剪辑_$stamp.${format.extension}';
}

/// 同名冲突自动追加 (2)、(3)… 禁止静默覆盖其他文件。
String resolveNameConflict(String name, List<String> existing) {
  if (!existing.contains(name)) return name;
  final int dot = name.lastIndexOf('.');
  final String stem = dot > 0 ? name.substring(0, dot) : name;
  final String ext = dot > 0 ? name.substring(dot) : '';
  for (int i = 2; i < 1000; i++) {
    final String candidate = '$stem ($i)$ext';
    if (!existing.contains(candidate)) return candidate;
  }
  return '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext';
}

String _two(int v) => v.toString().padLeft(2, '0');

/// 数字夹取，避免依赖 Flutter 内部 API。
double clampNum(num value, double low, double high) {
  if (value < low) return low;
  if (value > high) return high;
  return value.toDouble();
}

