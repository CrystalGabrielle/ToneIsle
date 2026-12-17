import 'export_spec.dart';

/// 外观模式（domain 层不依赖 Flutter，MaterialApp.themeMode 在 app.dart 映射）。
enum AppThemeMode { system, light, dark }

extension AppThemeModeX on AppThemeMode {
  String get label => switch (this) {
        AppThemeMode.system => '跟随系统',
        AppThemeMode.light => '浅色',
        AppThemeMode.dark => '深色',
      };
}

/// 屏幕方向偏好（PRD §16.4）：横屏便于时间轴横向操作，也可锁定竖屏。
enum AppOrientation { system, portrait, landscape }

extension AppOrientationX on AppOrientation {
  String get label => switch (this) {
        AppOrientation.system => '跟随系统',
        AppOrientation.portrait => '锁定竖屏',
        AppOrientation.landscape => '锁定横屏',
      };
}

/// 全局设置（PRD §6.3）：私有目录 JSON 持久化，损坏时回落默认值。
class AppSettings {
  const AppSettings({
    this.defaultFormat = ExportFormat.mp3,
    this.defaultBitrate = 192,
    this.themeMode = AppThemeMode.system,
    this.snapEnabled = true,
    this.orientation = AppOrientation.system,
  });

  final ExportFormat defaultFormat;
  final int defaultBitrate;
  final AppThemeMode themeMode;
  final bool snapEnabled;
  final AppOrientation orientation;

  AppSettings copyWith({
    ExportFormat? defaultFormat,
    int? defaultBitrate,
    AppThemeMode? themeMode,
    bool? snapEnabled,
    AppOrientation? orientation,
  }) =>
      AppSettings(
        defaultFormat: defaultFormat ?? this.defaultFormat,
        defaultBitrate: defaultBitrate ?? this.defaultBitrate,
        themeMode: themeMode ?? this.themeMode,
        snapEnabled: snapEnabled ?? this.snapEnabled,
        orientation: orientation ?? this.orientation,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': schemaVersion,
        'defaultFormat': defaultFormat.name,
        'defaultBitrate': defaultBitrate,
        'themeMode': themeMode.name,
        'snapEnabled': snapEnabled,
        'orientation': orientation.name,
      };

  static const int schemaVersion = 2;

  static AppSettings fromJson(Map<String, Object?> json) {
    final int version = (json['schemaVersion'] as num?)?.toInt() ?? 0;
    if (version > schemaVersion) return const AppSettings();
    final int bitrate = (json['defaultBitrate'] as num?)?.toInt() ?? 192;
    return AppSettings(
      defaultFormat: ExportFormat.values.firstWhere(
        (ExportFormat f) => f.name == json['defaultFormat'],
        orElse: () => ExportFormat.mp3,
      ),
      defaultBitrate: <int>[128, 192, 256, 320].contains(bitrate) ? bitrate : 192,
      themeMode: AppThemeMode.values.firstWhere(
        (AppThemeMode m) => m.name == json['themeMode'],
        orElse: () => AppThemeMode.system,
      ),
      snapEnabled: json['snapEnabled'] as bool? ?? true,
      // v1 草稿无此字段：默认跟随系统，兼容旧 settings.json。
      orientation: AppOrientation.values.firstWhere(
        (AppOrientation o) => o.name == json['orientation'],
        orElse: () => AppOrientation.system,
      ),
    );
  }
}
