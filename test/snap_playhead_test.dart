import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:toneisle/application/mix_controller.dart';
import 'package:toneisle/application/project_controller.dart';
import 'package:toneisle/domain/audio_source.dart';
import 'package:toneisle/domain/edit_command.dart';
import 'package:toneisle/domain/export_spec.dart';
import 'package:toneisle/domain/snap_targets.dart';
import 'package:toneisle/domain/trim_range.dart';
import 'package:toneisle/infrastructure/audio_engine_channel.dart';
import 'package:toneisle/infrastructure/draft_repository.dart';
import 'package:toneisle/infrastructure/mix_draft_repository.dart';
import 'package:toneisle/presentation/widgets/position_bar.dart';

class _Engine extends MockAudioEngine {
  int? lastStartMs;
  int? lastEndMs;
  String? lastUri;
  int? seekMs;

  @override
  Future<AudioSource> probe(String uri) async => AudioSource(
        uri: uri,
        displayName: '$uri.mp3',
        durationMs: 10000,
        sampleRate: 44100,
        channels: 2,
        codec: AudioCodec.mp3,
        sizeBytes: 160000,
      );

  @override
  Future<List<double>> peaks(String uri, int bucketCount, TrimRange range) async =>
      List<double>.filled(20, 0.5);

  @override
  Future<void> play({
    required String uri,
    required int startMs,
    required int endMs,
    double rate = 1,
    bool abLoop = false,
  }) async {
    lastUri = uri;
    lastStartMs = startMs;
    lastEndMs = endMs;
  }

  @override
  Future<void> seek(int ms) async => seekMs = ms;

  @override
  Future<String> mixPreview(ExportSpec spec) async => '/tmp/mix_preview.m4a';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('磁吸工具', () {
    test('命中锚点、网格回落、排除自身、关闭时原样返回', () {
      expect(snapTime(4070, anchors: <int>[4000, 6000], thresholdMs: 250), 4000);
      expect(snapTime(1234, anchors: <int>[0], thresholdMs: 250, gridMs: 100), 1200);
      expect(snapTime(4070, anchors: <int>[4070, 4000], thresholdMs: 250,
          ignore: 4070), 4000);
      expect(snapTime(4070, anchors: <int>[4000], thresholdMs: -1), 4070);
      expect(snapTime(-20, anchors: <int>[0], thresholdMs: 250, minMs: 0), 0);
    });
  });

  group('单轨：磁吸与试听条', () {
    test('吸附到编辑片段边界、选区边界，关闭后自由定位', () async {
      final _Engine engine = _Engine();
      final ProjectController c = ProjectController(
        engine: engine,
        drafts: InMemoryDraftRepository(),
      );
      await c.openProject(AudioSource.demo(durationMs: 10000));
      c.applyCommand(const EditCommand(
        type: EditCommandType.mute,
        params: <String, num>{'startMs': 4000, 'endMs': 6000},
      ));
      expect(c.snapTargets(), containsAll(<int>[4000, 6000]));
      expect(c.snap(4070), 4000);
      expect(c.snap(5950, ignore: 6000), 5950);

      c.setRange(const TrimRange(startMs: 2000, endMs: 8000));
      c.setPlayhead(3000);
      expect(c.snapPlayhead(2070), 2000);
      c.movePlayhead(2070);
      expect(c.playheadMs, 2000);
      c.setSnapEnabled(false);
      c.movePlayhead(2137);
      expect(c.playheadMs, 2137);
      c.dispose();
    });

    test('每次播放从试听条开始，试听选区从选区起点开始', () async {
      final _Engine engine = _Engine();
      final ProjectController c = ProjectController(
        engine: engine,
        drafts: InMemoryDraftRepository(),
      );
      await c.openProject(AudioSource.demo(durationMs: 10000));
      c.setRange(const TrimRange(startMs: 2000, endMs: 8000));
      c.setPlayhead(3500);
      c.setPlaying(true);
      expect(engine.lastStartMs, 3500);
      expect(engine.lastEndMs, 8000);

      c.setPlayhead(9000);
      c.setPlaying(false);
      c.setPlaying(true);
      expect(engine.lastStartMs, 9000);
      expect(engine.lastEndMs, 10000);

      c.playSelection();
      expect(c.playheadMs, 2000);
      expect(engine.lastStartMs, 2000);
      expect(engine.lastEndMs, 8000);
      c.dispose();
    });
  });

  group('多轨：磁吸、选区/试听条分离与试听起点', () {
    test('片段与选区对齐、试听条独立吸附、关闭后自由', () async {
      final _Engine engine = _Engine();
      final MixController c = MixController(
        engine: engine,
        drafts: InMemoryMixDraftRepository(),
      );
      expect(await c.addFromUri('content://demo/a'), isNull);
      expect(await c.addFromUri('content://demo/b'), isNull);
      c.updateTrack(c.tracks[1].id, offsetMs: 6000);
      expect(c.snapTargets(), containsAll(<int>[6000, 16000]));
      expect(c.snapMs(6070), 6000);

      c.setSelection(4000, 8000);
      c.setPlayhead(1000);
      expect(c.snapPlayhead(4050), 4000);
      c.movePlayhead(4050);
      expect(c.playheadMs, 4000);
      // 拖动选区不改变播放头（两者分离由时间轴手势保证，控制器不联动）。
      final int before = c.playheadMs;
      c.setSelection(2000, 9000);
      expect(c.playheadMs, before);

      c.setSnap(false);
      c.movePlayhead(6123);
      expect(c.playheadMs, 6123);
      expect(c.snapMs(6123), 6123);
      c.dispose();
    });

    test('试听混音从试听条开始，试听选区从选区起点开始', () async {
      final _Engine engine = _Engine();
      final MixController c = MixController(
        engine: engine,
        drafts: InMemoryMixDraftRepository(),
      );
      expect(await c.addFromUri('content://demo/a'), isNull);
      c.setPlayhead(3000);
      await c.togglePreview();
      expect(engine.lastUri, '/tmp/mix_preview.m4a');
      expect(engine.lastStartMs, 3000);
      expect(engine.lastEndMs, c.outputDurationMs);

      c.setSelection(4000, 7000);
      await c.previewSelection();
      expect(engine.lastStartMs, 4000);
      expect(engine.lastEndMs, 7000);
      expect(c.playheadMs, 4000);
      c.dispose();
    });
  });

  testWidgets('定位栏：坐标输入、微调与磁吸开关', (WidgetTester tester) async {
    bool snap = true;
    int? playhead;
    int? start;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PositionBar(
          playheadMs: 3000,
          range: const TrimRange(startMs: 2000, endMs: 8000),
          durationMs: 10000,
          snap: snap,
          onSnapChanged: (bool v) => snap = v,
          onPlayheadChanged: (int v) => playhead = v,
          onRangeChanged: (int? s, int? e) => start = s,
        ),
      ),
    ));
    expect(find.text('00:03.000'), findsOneWidget);
    expect(find.text('选区起点'), findsOneWidget);
    expect(find.text('磁吸 开'), findsOneWidget);

    await tester.tap(find.text('磁吸 开'));
    await tester.pump();
    expect(snap, isFalse);

    await tester.tap(find.text('试听条'));
    await tester.pumpAndSettle();
    expect(find.text('设置试听条位置'), findsOneWidget);
    // 固定格式：分 / 秒 / 毫秒三个数字框，不能输入冒号。
    await tester.enterText(find.byType(TextField).at(1), '07');
    await tester.enterText(find.byType(TextField).at(2), '500');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(playhead, 7500);

    await tester.tap(find.text('选区起点'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('纯毫秒'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1500');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(start, 1500);
  });
}
