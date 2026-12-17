import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:toneisle/application/mix_controller.dart';
import 'package:toneisle/application/project_controller.dart';
import 'package:toneisle/domain/audio_source.dart';
import 'package:toneisle/domain/export_spec.dart';
import 'package:toneisle/domain/mix_clip.dart';
import 'package:toneisle/domain/mix_project.dart';
import 'package:toneisle/domain/mix_track.dart';
import 'package:toneisle/domain/trim_range.dart';
import 'package:toneisle/infrastructure/audio_engine_channel.dart';
import 'package:toneisle/infrastructure/draft_repository.dart';
import 'package:toneisle/infrastructure/mix_draft_repository.dart';
import 'package:toneisle/presentation/mix/mix_page.dart';
import 'package:toneisle/presentation/mix/mix_timeline.dart';

class _Engine extends MockAudioEngine {
  @override
  Future<AudioSource> probe(String uri) async => AudioSource(
        uri: uri,
        displayName: '音轨_$uri.mp3',
        durationMs: 10000,
        sampleRate: 44100,
        channels: 2,
        codec: AudioCodec.mp3,
        sizeBytes: 160000,
      );

  @override
  Future<List<double>> peaks(String uri, int bucketCount, TrimRange range) async =>
      List<double>.filled(40, 0.6);
}

AudioSource _source(String id) => AudioSource(
      uri: 'content://demo/$id',
      displayName: '$id.mp3',
      durationMs: 10000,
      sampleRate: 44100,
      channels: 2,
      codec: AudioCodec.mp3,
      sizeBytes: 160000,
    );

MixTrack _track(String id, {List<MixClip>? clips}) => MixTrack(
      id: id,
      source: _source(id),
      clips: clips ??
          <MixClip>[
            MixClip(id: '${id}_c0', sourceStartMs: 0, sourceEndMs: 10000, offsetMs: 0),
          ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('片段模型', () {
    test('clampTo 保证源内区间、最短长度与淡变上限', () {
      final MixClip clip = const MixClip(
        id: 'c',
        sourceStartMs: -500,
        sourceEndMs: 999999,
        offsetMs: -20,
        gainDb: 99,
        fadeInMs: 999999,
        fadeOutMs: 999999,
      ).clampTo(10000);
      expect(clip.sourceStartMs, 0);
      expect(clip.sourceEndMs, 10000);
      expect(clip.offsetMs, 0);
      expect(clip.gainDb, 24);
      expect(clip.fadeInMs, 10000);
      expect(clip.lengthMs, 10000);
      expect(clip.endMs, 10000);
    });

    test('一轨多片段决定输出时长并写入 tracks.clips 契约', () {
      final MixTrack track = _track('a', clips: <MixClip>[
        const MixClip(id: 'c0', sourceStartMs: 0, sourceEndMs: 4000, offsetMs: 0),
        const MixClip(id: 'c1', sourceStartMs: 4000, sourceEndMs: 9000, offsetMs: 7000),
      ]);
      final MixProject project = MixProject(id: 'mix', tracks: <MixTrack>[track]);
      expect(project.outputDurationMs, 12000);
      expect(project.clipCount, 2);
      final Map<String, Object?> map = project.toExportTracks().single;
      expect(map['clips'], isA<List<Map<String, Object?>>>());
      expect((map['clips']! as List<Object?>).length, 2);
      final ExportSpec spec = ExportSpec(
        projectId: 'mix',
        range: const TrimRange(startMs: 0, endMs: 0),
        format: ExportFormat.mp3,
        bitrateKbps: 192,
        strategy: WriteStrategy.saveAs,
        durationMs: 0,
        fileName: '合成.mp3',
        tracks: project.toExportTracks(),
      );
      expect(spec.mixDurationMs, 12000);
      expect(spec.outputDurationMs, 12000);
      expect(spec.mixClipCount, 2);
      expect(spec.validate(freeBytes: 1 << 30), isNull);
    });

    test('schemaVersion 2 草稿往返，旧版扁平草稿自动迁移为单片段', () {
      final MixProject project = MixProject(
        id: 'mix_current',
        tracks: <MixTrack>[_track('a').copyWith(gainDb: -4, muted: true)],
      );
      final MixProject? restored = MixProject.fromJson(project.toJson());
      expect(restored, isNotNull);
      expect(restored!.tracks.single.clips.single.id, 'a_c0');
      expect(restored.tracks.single.gainDb, -4);
      expect(restored.tracks.single.muted, isTrue);

      final Map<String, Object?> legacy = <String, Object?>{
        'schemaVersion': 1,
        'id': 'mix_current',
        'tracks': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'old',
            'source': <String, Object?>{
              'uri': 'content://demo/old',
              'displayName': 'old.mp3',
              'durationMs': 10000,
              'codec': 'mp3',
            },
            'offsetMs': 2500,
            'trim': <String, Object?>{'startMs': 1000, 'endMs': 6000},
            'gainDb': -2,
            'fadeInMs': 500,
          },
        ],
      };
      final MixProject? migrated = MixProject.fromJson(legacy);
      expect(migrated, isNotNull);
      final MixClip clip = migrated!.tracks.single.clips.single;
      expect(clip.offsetMs, 2500);
      expect(clip.sourceStartMs, 1000);
      expect(clip.sourceEndMs, 6000);
      expect(clip.fadeInMs, 500);
      expect(migrated.tracks.single.gainDb, -2);
      expect(migrated.outputDurationMs, 7500);
      expect(MixProject.fromJson(<String, Object?>{'schemaVersion': 99}), isNull);
    });
  });

  group('片段编辑用例', () {
    test('移动 / 裁剪 / 分割后不变量成立，撤销重做可回退', () async {
      final MixController c = MixController(engine: _Engine(), drafts: InMemoryMixDraftRepository());
      expect(await c.addFromUri('content://demo/a'), isNull);
      final String trackId = c.tracks.single.id;
      final String clipId = c.tracks.single.clips.single.id;
      expect(c.outputDurationMs, 10000);

      c.updateClip(trackId, clipId, offsetMs: 4000);
      expect(c.outputDurationMs, 14000);
      expect(c.selectedClipId, clipId); // 新轨自动选中首片段，更新不会改变选中项

      c.beginGesture();
      c.updateClip(trackId, clipId, sourceStartMs: 2000, offsetMs: 6000);
      c.updateClip(trackId, clipId, sourceStartMs: 3000, offsetMs: 7000);
      c.endGesture();
      final MixClip edited = c.tracks.single.clips.single;
      expect(edited.sourceStartMs, 3000);
      expect(edited.lengthMs, 7000);
      expect(c.outputDurationMs, 14000);
      expect(c.canUndo, isTrue);
      c.undo(); // 整段手势一次撤销回到偏移 4000
      expect(c.tracks.single.clips.single.offsetMs, 4000);
      expect(c.tracks.single.clips.single.sourceStartMs, 0);
      c.redo();
      expect(c.tracks.single.clips.single.sourceStartMs, 3000);

      final int splits = c.splitAt(9000);
      expect(splits, 1);
      expect(c.clipCount, 2);
      expect(c.outputDurationMs, 14000); // 分割不改变时间轴总长
      final List<MixClip> clips = c.tracks.single.clips;
      expect(clips.first.endMs, 9000);
      expect(clips.last.offsetMs, 9000);
      expect(clips.first.sourceEndMs, clips.last.sourceStartMs);

      // 删除只去掉当前点选的那一块，另一段还在。
      expect(c.hasSelection, isTrue);
      expect(c.deleteSelection(), 1);
      expect(c.clipCount, 1);
      expect(c.tracks.single.clips.single.offsetMs, 9000);
      c.dispose();
    });

    test('切割选区成音频块，静音增益淡入作用于整块', () async {
      final MixController c = MixController(engine: _Engine(), drafts: InMemoryMixDraftRepository());
      expect(await c.addFromUri('content://demo/a'), isNull);
      final String trackId = c.tracks.single.id;
      final String clipId = c.tracks.single.clips.single.id;
      c.selectClip(trackId, clipId);
      c.setSelection(2000, 5000);
      expect(c.cutSelection(), 1);
      expect(c.clipCount, 3);
      expect(c.selection.startMs, 2000);
      expect(c.selection.endMs, 5000);
      final MixClip piece =
          c.tracks.single.clips.firstWhere((MixClip x) => x.offsetMs == 2000);
      expect(piece.lengthMs, 3000);
      expect(c.selectedClip?.id, piece.id);
      expect(c.outputDurationMs, 10000);

      expect(c.muteSelection(), 1);
      expect(c.clipCount, 3);
      expect(c.tracks.single.clips.where((MixClip x) => x.muted).length, 1);
      expect(piece.muted, isFalse);
      expect(
        c.tracks.single.clips.firstWhere((MixClip x) => x.id == c.selectedClip?.id).muted,
        isTrue,
      );
      expect(c.gainSelection(3), 1);
      expect(
        c.tracks.single.clips.where((MixClip x) => x.gainDb == 3).length,
        1,
      );
      expect(c.fadeSelectionIn(500), 1);
      expect(
        c.tracks.single.clips.where((MixClip x) => x.fadeInMs == 500).length,
        1,
      );

      c.setSelection(1000, 4000);
      expect(c.copySelection(), greaterThan(0));
      expect(c.hasClipboard, isTrue);
      expect(c.pasteAt(12000), greaterThan(0));
      expect(c.tracks.single.clips.any((MixClip x) => x.offsetMs == 12000), isTrue);

      c.clearSelection();
      expect(c.hasSelection, isTrue);
      expect(c.selection.startMs, 0);
      expect(c.selection.endMs, c.outputDurationMs);

      expect(await c.addFromUri('content://demo/b'), isNull);
      expect(c.tracks.length, 2);
      final int keptClips = c.tracks.first.clips.length;
      c.selectClip(c.tracks.last.id, c.tracks.last.clips.single.id);
      final int mutedBefore = c.tracks.first.clips.where((MixClip x) => x.muted).length;
      expect(c.muteSelection(), 1);
      expect(c.tracks.first.clips.where((MixClip x) => x.muted).length, mutedBefore);
      expect(c.tracks.last.clips.every((MixClip x) => x.muted), isTrue);
      expect(c.deleteSelection(), 1);
      expect(c.tracks.first.clips.length, keptClips);
      expect(c.tracks.last.clips, isEmpty);
      for (final MixTrack track in c.tracks) {
        for (final MixClip clip in track.clips) {
          expect(clip.lengthMs, greaterThanOrEqualTo(MixClip.minLengthMs));
          expect(clip.sourceEndMs, lessThanOrEqualTo(10000));
        }
      }
      c.dispose();
    });

    test('录音写入固定音轨，起点是试听条', () async {
      final MixController c = MixController(engine: _Engine(), drafts: InMemoryMixDraftRepository());
      expect(await c.addFromUri('content://demo/a'), isNull);
      c.setPlayhead(2500);
      expect(await c.recordOntoFixedTrack('content://rec/1', offsetMs: c.playheadMs), isNull);
      expect(c.tracks.length, 2);
      c.setPlayhead(8000);
      expect(await c.recordOntoFixedTrack('content://rec/2', offsetMs: c.playheadMs), isNull);
      expect(c.tracks.length, 2);
      final MixTrack recorded =
          c.tracks.singleWhere((MixTrack t) => t.id == MixController.recordTrackId);
      expect(recorded.source.displayName, '录音');
      expect(recorded.clips.length, 2);
      expect(recorded.clips.first.offsetMs, 2500);
      expect(recorded.clips.first.sourceUri, 'content://rec/1');
      expect(recorded.clips.last.offsetMs, 8000);
      expect(recorded.clips.last.sourceUri, 'content://rec/2');
      c.dispose();
    });

    test('复制片段、吸附与片段上限校验', () async {
      final MixController c = MixController(engine: _Engine(), drafts: InMemoryMixDraftRepository());
      expect(await c.addFromUri('content://demo/a'), isNull);
      c.selectClip(c.tracks.single.id, c.tracks.single.clips.single.id);
      c.duplicateClip();
      expect(c.clipCount, 2);
      expect(c.outputDurationMs, 20000);
      expect(c.buildSpec(format: ExportFormat.mp3, bitrateKbps: 192, fileName: 'x.mp3').tracks.length, 1);
      c.setSnap(false);
      expect(c.snapMs(1234), 1234);
      c.setSnap(true);
      expect(c.snapMs(1234), 1200);
      c.dispose();
    });
  });

  testWidgets('多轨页渲染 Audition 式时间轴与编辑工具条', (WidgetTester tester) async {
    final InMemoryMixDraftRepository drafts = InMemoryMixDraftRepository(
      MixProject(id: 'mix_current', tracks: <MixTrack>[_track('a'), _track('b')]),
    );
    final MixController mix = MixController(engine: _Engine(), drafts: drafts);
    await mix.restore();
    final ProjectController controller = ProjectController(
      engine: _Engine(),
      drafts: InMemoryDraftRepository(),
    );
    await tester.pumpWidget(MaterialApp(home: MixPage(controller: controller, mixController: mix)));
    await tester.pump();
    expect(find.text('多轨合成'), findsOneWidget);
    expect(find.byType(MixTimeline), findsOneWidget);
    expect(find.text('添加音轨'), findsOneWidget);
    expect(find.text('分割'), findsNothing);
    expect(find.text('切割'), findsOneWidget);
    expect(find.text('删除音频块'), findsOneWidget);
    expect(find.text('静音音频块'), findsOneWidget);
    expect(find.text('复制音频块'), findsOneWidget);
    expect(find.text('全选'), findsOneWidget);
    expect(find.text('还没有音轨'), findsNothing);
    controller.dispose();
  });
}
