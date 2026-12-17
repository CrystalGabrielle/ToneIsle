import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:toneisle/application/mix_controller.dart';
import 'package:toneisle/application/project_controller.dart';
import 'package:toneisle/domain/audio_source.dart';
import 'package:toneisle/domain/export_spec.dart';
import 'package:toneisle/domain/mix_project.dart';
import 'package:toneisle/domain/mix_track.dart';
import 'package:toneisle/domain/trim_range.dart';
import 'package:toneisle/infrastructure/audio_engine_channel.dart';
import 'package:toneisle/infrastructure/draft_repository.dart';
import 'package:toneisle/infrastructure/mix_draft_repository.dart';
import 'package:toneisle/presentation/mix/mix_page.dart';

class _MixEngine extends MockAudioEngine {
  String? playedUri;
  ExportSpec? lastPreview;

  @override
  Future<AudioSource> probe(String uri) async => AudioSource(
        uri: uri,
        displayName: '音轨_$uri.mp3',
        durationMs: 12000,
        sampleRate: 44100,
        channels: 2,
        codec: AudioCodec.mp3,
        sizeBytes: 190000,
      );

  @override
  Future<List<double>> peaks(String uri, int bucketCount, TrimRange range) async =>
      List<double>.filled(20, 0.5);

  @override
  Future<String> mixPreview(ExportSpec spec) async {
    lastPreview = spec;
    return '/data/user/0/com.toneisle.toneisle/cache/preview.m4a';
  }

  @override
  Future<void> play({
    required String uri,
    required int startMs,
    required int endMs,
    double rate = 1,
    bool abLoop = false,
  }) async {
    playedUri = uri;
  }
}

MixTrack _track(String id, {int offset = 0, int start = 0, int end = 12000}) => MixTrack(
      id: id,
      source: AudioSource(
        uri: 'content://demo/$id',
        displayName: '$id.mp3',
        durationMs: 12000,
        sampleRate: 44100,
        channels: 2,
        codec: AudioCodec.mp3,
        sizeBytes: 190000,
      ),
      offsetMs: offset,
      trim: TrimRange(startMs: start, endMs: end),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('多轨领域模型', () {
    test('合成时长取最靠后音轨的结束点', () {
      final MixProject project = MixProject(
        id: 'mix',
        tracks: <MixTrack>[
          _track('a'),
          _track('b', offset: 5000, start: 2000, end: 7000),
        ],
      );
      expect(project.outputDurationMs, 12000);
      expect(project.tracks[1].endMs, 10000);
      expect(project.toExportTracks().length, 2);
      expect(project.toExportTracks()[1]['offsetMs'], 5000);
      expect(project.toExportTracks()[1]['startMs'], 2000);
    });

    test('偏移超出片段长度时决定总时长', () {
      expect(
        MixProject(id: 'mix', tracks: <MixTrack>[_track('a', offset: 30000)]).outputDurationMs,
        42000,
      );
    });

    test('草稿 JSON 往返，损坏或高版本安全降级', () {
      final MixProject original = MixProject(
        id: 'mix_current',
        tracks: <MixTrack>[
          _track('a').copyWith(gainDb: -6, muted: true, fadeInMs: 800, fadeOutMs: 1200),
        ],
        updatedAtMs: 1765872000000,
      );
      final MixProject? restored = MixProject.fromJson(original.toJson());
      expect(restored, isNotNull);
      expect(restored!.tracks.length, 1);
      expect(restored.tracks.first.gainDb, -6);
      expect(restored.tracks.first.muted, isTrue);
      expect(restored.tracks.first.fadeInMs, 800);
      expect(restored.tracks.first.fadeOutMs, 1200);
      expect(restored.tracks.first.source.displayName, 'a.mp3');
      expect(MixProject.fromJson(<String, Object?>{'schemaVersion': 99}), isNull);
      expect(MixProject.fromJson(<String, Object?>{'schemaVersion': 1, 'tracks': 'oops'}), isNull);
    });

    test('草稿最多恢复 8 条音轨', () {
      final MixProject project = MixProject(
        id: 'mix',
        tracks: List<MixTrack>.generate(12, (int i) => _track('t$i')),
      );
      expect(MixProject.fromJson(project.toJson())!.tracks.length, MixProject.maxTracks);
    });
  });

  group('多轨导出规格', () {
    test('tracks 决定输出时长并写入通道参数', () {
      final ExportSpec spec = ExportSpec(
        projectId: 'mix_current',
        range: const TrimRange(startMs: 0, endMs: 0),
        format: ExportFormat.mp3,
        bitrateKbps: 192,
        strategy: WriteStrategy.saveAs,
        durationMs: 0,
        fileName: '合成.mp3',
        tracks: <Map<String, Object?>>[
          _track('a').toExportMap(),
          _track('b', offset: 5000, end: 8000).toExportMap(),
        ],
      );
      expect(spec.mixDurationMs, 13000);
      expect(spec.outputDurationMs, 13000);
      expect(spec.toMap()['tracks'], isA<List<Map<String, Object?>>>());
      // 多轨不要求单轨选区合法，且不受 speed 影响。
      expect(spec.validate(freeBytes: 1 << 30), isNull);
    });

    test('超过 8 轨被拒绝', () {
      final ExportSpec spec = ExportSpec(
        projectId: 'mix',
        range: const TrimRange(startMs: 0, endMs: 1000),
        format: ExportFormat.mp3,
        bitrateKbps: 192,
        strategy: WriteStrategy.saveAs,
        durationMs: 1000,
        fileName: '合成.mp3',
        tracks: List<Map<String, Object?>>.generate(9, (int i) => _track('t$i').toExportMap()),
      );
      expect(spec.validate(freeBytes: 1 << 30), contains('8 条音轨'));
    });
  });

  group('多轨控制器', () {
    test('添加 / 编辑 / 删除 / 试听 / 导出规格', () async {
      final _MixEngine engine = _MixEngine();
      final InMemoryMixDraftRepository drafts = InMemoryMixDraftRepository();
      final MixController c = MixController(engine: engine, drafts: drafts);
      expect(await c.addFromUri('content://demo/a'), isNull);
      expect(await c.addFromUri('content://demo/b'), isNull);
      expect(await c.addFromUri('content://demo/a'), contains('已在音轨列表'));
      expect(c.tracks.length, 2);
      expect(c.outputDurationMs, 12000);
      expect(c.peaksOf(c.tracks.first.id).length, 20);

      c.updateTrack(c.tracks[1].id, offsetMs: 6000, gainDb: -3, muted: false);
      expect(c.outputDurationMs, 18000);
      final ExportSpec spec = c.buildSpec(
        format: ExportFormat.wav,
        bitrateKbps: 192,
        fileName: '合成.wav',
      );
      expect(spec.tracks.length, 2);
      expect(spec.mixDurationMs, 18000);
      expect(spec.strategy, WriteStrategy.saveAs);
      expect(spec.toMap()['tracks'], isNotNull);

      await c.togglePreview();
      expect(c.previewing, isTrue);
      expect(engine.playedUri, '/data/user/0/com.toneisle.toneisle/cache/preview.m4a');
      expect(engine.lastPreview!.format, ExportFormat.aac);
      await c.togglePreview();
      expect(c.previewing, isFalse);

      c.removeTrack(c.tracks.first.id);
      expect(c.tracks.length, 1);
      await c.clearAll();
      expect(c.tracks, isEmpty);
      expect(await drafts.load(), isNull);
      c.dispose();
    });

    test('进入多轨丢弃上次工程', () async {
      final InMemoryMixDraftRepository drafts = InMemoryMixDraftRepository();
      await drafts.save(MixProject(
        id: 'mix_current',
        tracks: <MixTrack>[_track('a', offset: 4000)],
      ));
      final MixController c = MixController(engine: _MixEngine(), drafts: drafts);
      await c.startFresh();
      expect(c.tracks, isEmpty);
      expect(c.loading, isFalse);
      expect(await drafts.load(), isNull);
      c.dispose();
    });

    test('冷启动恢复草稿', () async {
      final InMemoryMixDraftRepository drafts = InMemoryMixDraftRepository();
      await drafts.save(MixProject(
        id: 'mix_current',
        tracks: <MixTrack>[_track('a', offset: 4000).copyWith(gainDb: 2)],
      ));
      final MixController c = MixController(engine: _MixEngine(), drafts: drafts);
      await c.restore();
      expect(c.tracks.length, 1);
      expect(c.outputDurationMs, 16000);
      expect(c.tracks.first.gainDb, 2);
      expect(c.peaksOf('a').length, 20);
      c.dispose();
    });
  });

  testWidgets('多轨页渲染入口与空状态', (WidgetTester tester) async {
    final ProjectController controller = ProjectController(
      engine: _MixEngine(),
      drafts: InMemoryDraftRepository(),
    );
    final MixController mix = MixController(
      engine: _MixEngine(),
      drafts: InMemoryMixDraftRepository(),
    );
    await tester.pumpWidget(MaterialApp(home: MixPage(controller: controller, mixController: mix)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('多轨合成'), findsOneWidget);
    expect(find.text('添加音轨'), findsOneWidget);
    expect(find.textContaining('还没有音轨'), findsOneWidget);
    expect(find.text('合成导出'), findsOneWidget);
    controller.dispose();
  });
}
