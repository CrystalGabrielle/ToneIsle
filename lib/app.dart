import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'application/project_controller.dart';
import 'domain/app_settings.dart';
import 'infrastructure/audio_engine_channel.dart';
import 'infrastructure/file_service.dart';
import 'presentation/home/home_page.dart';
import 'presentation/mix/mix_page.dart';
import 'theme/app_theme.dart';

/// 应用根组件。M1 起使用 [NativeAudioEngine] 对接原生 FFmpeg 音频引擎。
class ToneIsleApp extends StatefulWidget {
  const ToneIsleApp({super.key});

  @override
  State<ToneIsleApp> createState() => _ToneIsleAppState();
}

class _ToneIsleAppState extends State<ToneIsleApp> {
  late final NativeAudioEngine _engine;
  late final ProjectController _controller;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  ThemeMode _themeMode = ThemeMode.system;
  AppOrientation? _appliedOrientation;

  @override
  void initState() {
    super.initState();
    _engine = NativeAudioEngine();
    _controller = ProjectController(
      engine: _engine,
      fileService: const NativeFileService(),
    );
    _controller.addListener(_syncTheme);
    _applyOrientation();
    // 必须等首帧完成，否则 navigatorKey.currentState 尚未挂载，探测成功也无法跳转。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_loadSettings());
      unawaited(_checkSharedAudio());
    });
  }

  Future<void> _loadSettings() async {
    await _controller.loadSettings();
    _syncTheme();
  }

  /// 只在主题真正变化时重建 MaterialApp，避免播放头事件（100ms）触发整树重建。
  void _syncTheme() {
    final ThemeMode next = switch (_controller.settings.themeMode) {
      AppThemeMode.system => ThemeMode.system,
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.dark => ThemeMode.dark,
    };
    if (next != _themeMode && mounted) setState(() => _themeMode = next);
    _applyOrientation();
  }

  /// 屏幕方向偏好：默认允许竖屏 + 双向横屏，用户可在设置里锁定横屏方便编辑时间轴。
  void _applyOrientation() {
    final AppOrientation current = _controller.settings.orientation;
    if (current == _appliedOrientation) return;
    _appliedOrientation = current;
    final List<DeviceOrientation> allowed = switch (current) {
      AppOrientation.portrait => <DeviceOrientation>[
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ],
      AppOrientation.landscape => <DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      AppOrientation.system => <DeviceOrientation>[
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
    };
    unawaited(SystemChrome.setPreferredOrientations(allowed));
  }

  /// 从其他 App 分享音频进来时，探测后直接进入编辑器。
  Future<void> _checkSharedAudio() async {
    try {
      final Map<String, String>? shared = await const NativeFileService().getSharedAudio();
      if (kDebugMode) debugPrint('[ToneIsle] shared audio: $shared');
      if (shared == null) return;
      final String? uri = shared['uri'];
      if (uri == null || uri.isEmpty) return;
      NavigatorState? navigator = _navigatorKey.currentState;
      if (navigator == null) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        navigator = _navigatorKey.currentState;
      }
      await navigator?.push(
        MaterialPageRoute<void>(
          builder: (_) => MixPage(controller: _controller, initialUri: uri),
        ),
      );
    } on Object catch (error) {
      // 分享方给的临时 URI 权限可能已失效：不再静默无反应，明确引导改用应用内导入。
      if (kDebugMode) debugPrint('[ToneIsle] shared audio failed: $error');
      final BuildContext? ctx = _navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) {
        ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
          const SnackBar(content: Text('分享的音频无法读取，请从首页打开多轨后再添加')),
        );
      }
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncTheme);
    _controller.dispose();
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '音屿 ToneIsle',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _themeMode,
      navigatorKey: _navigatorKey,
      home: HomePage(controller: _controller),
    );
  }
}
