import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toneisle/application/project_controller.dart';
import 'package:toneisle/domain/app_settings.dart';
import 'package:toneisle/domain/export_spec.dart';
import 'package:toneisle/domain/trim_range.dart';
import 'package:toneisle/infrastructure/audio_engine_channel.dart';
import 'package:toneisle/infrastructure/draft_repository.dart';
import 'package:toneisle/infrastructure/file_service.dart';
import 'package:toneisle/infrastructure/recorder_service.dart';
import 'package:toneisle/infrastructure/settings_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel recorder = MethodChannel('com.toneisle/recorder');
  const MethodChannel files = MethodChannel('com.toneisle/files');

  setUp(() {
    final messenger = TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(recorder, null);
    messenger.setMockMethodCallHandler(files, null);
  });

  group('内置录音通道契约', () {
    test('start / stop 按 Map 解析录音文件', () async {
      MethodCall? seen;
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(recorder, (MethodCall call) async {
        seen = call;
        return <Object?, Object?>{
          'path': '/data/user/0/com.toneisle.toneisle/files/recordings/录音_1.m4a',
          'name': '录音_1.m4a',
          'sizeBytes': 48210,
          'createdAtMs': 1765872000000,
          'durationMs': 3200,
        };
      });

      final RecordingFile? started = await const RecorderService().start();
      expect(seen?.method, 'start');
      expect(started?.name, '录音_1.m4a');
      expect(started?.sizeBytes, 48210);
      expect(started?.durationMs, 3200);

      final RecordingFile? stopped = await const RecorderService().stop();
      expect(seen?.method, 'stop');
      expect(stopped?.path, contains('recordings'));
    });

    test('start 返回 null（权限被拒/占用）不抛异常', () async {
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(recorder, (MethodCall call) async => null);
      expect(await const RecorderService().start(), isNull);
    });

    test('list 只保留合法条目', () async {
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(recorder, (MethodCall call) async {
        return <Object?>[
          <Object?, Object?>{'path': '/x/a.m4a', 'name': 'a.m4a', 'sizeBytes': 10},
          <Object?, Object?>{'path': '', 'name': 'broken', 'sizeBytes': 0},
          'not-a-map',
        ];
      });
      final List<RecordingFile> items = await const RecorderService().list();
      expect(items.length, 1);
      expect(items.first.name, 'a.m4a');
    });
  });

  group('录音另存到设备', () {
    test('saveFile 沿用 Map 返回值契约', () async {
      MethodCall? seen;
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(files, (MethodCall call) async {
        seen = call;
        return <Object?, Object?>{
          'uri': 'content://com.android.externalstorage.documents/document/primary%3AMusic%2Fa.m4a',
          'displayName': 'a.m4a',
          'sizeBytes': 48210,
        };
      });
      final String? uri = await const NativeFileService().saveFile(
        path: '/data/local/a.m4a',
        fileName: 'a.m4a',
        mime: 'audio/mp4',
      );
      expect(seen?.method, 'saveFile');
      expect(seen?.arguments, <String, Object?>{
        'path': '/data/local/a.m4a',
        'fileName': 'a.m4a',
        'mime': 'audio/mp4',
      });
      expect(uri, contains('Music'));
    });
  });

  group('设置持久化', () {
    test('往返与非法值回落', () {
      const AppSettings settings = AppSettings(
        defaultFormat: ExportFormat.aac,
        defaultBitrate: 256,
        themeMode: AppThemeMode.dark,
        snapEnabled: false,
      );
      final AppSettings restored = AppSettings.fromJson(settings.toJson());
      expect(restored.defaultFormat, ExportFormat.aac);
      expect(restored.defaultBitrate, 256);
      expect(restored.themeMode, AppThemeMode.dark);
      expect(restored.snapEnabled, isFalse);
      expect(AppSettings.fromJson(<String, Object?>{'schemaVersion': 999}).themeMode,
          AppThemeMode.system);
      expect(AppSettings.fromJson(<String, Object?>{
        'schemaVersion': 1,
        'defaultBitrate': 999,
        'defaultFormat': 'nope',
      }).defaultBitrate, 192);
    });

    test('controller 写入仓库并在新实例恢复', () async {
      final InMemorySettingsRepository repo = InMemorySettingsRepository();
      final ProjectController first = ProjectController(
        engine: MockAudioEngine(),
        drafts: InMemoryDraftRepository(),
        settings: repo,
      );
      await first.updateSettings(const AppSettings(
        defaultFormat: ExportFormat.wav,
        themeMode: AppThemeMode.light,
        snapEnabled: false,
      ));
      expect(first.snapEnabled, isFalse);
      expect(first.settings.themeMode, AppThemeMode.light);

      final ProjectController second = ProjectController(
        engine: MockAudioEngine(),
        drafts: InMemoryDraftRepository(),
        settings: repo,
      );
      await second.loadSettings();
      expect(second.settings.defaultFormat, ExportFormat.wav);
      expect(second.snapEnabled, isFalse);
      second.setSnapEnabled(true);
      expect(repo.value.snapEnabled, isTrue);
      first.dispose();
      second.dispose();
    });
  });

  group('变速导出', () {
    ExportSpec spec(double speed) => ExportSpec(
          projectId: 'p',
          range: const TrimRange(startMs: 1000, endMs: 9000),
          format: ExportFormat.mp3,
          bitrateKbps: 192,
          strategy: WriteStrategy.saveAs,
          durationMs: 12000,
          fileName: 'a.mp3',
          speed: speed,
        );

    test('时长与体积随速度变化', () {
      expect(spec(1).outputDurationMs, 8000);
      expect(spec(2).outputDurationMs, 4000);
      expect(spec(0.5).outputDurationMs, 16000);
      expect(spec(2).estimateSizeBytes(), spec(1).estimateSizeBytes() ~/ 2);
      expect(spec(1).toMap()['speed'], 1);
      expect(spec(1.5).toMap()['speed'], 1.5);
    });

    test('速度越界被校验拦下', () {
      expect(spec(1).validate(freeBytes: 1 << 30), isNull);
      expect(spec(0.4).validate(freeBytes: 1 << 30), contains('播放速度'));
      expect(spec(2.5).validate(freeBytes: 1 << 30), contains('播放速度'));
    });
  });
}
