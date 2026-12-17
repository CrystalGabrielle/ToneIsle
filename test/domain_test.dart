import 'package:flutter_test/flutter_test.dart';

import 'package:toneisle/application/project_controller.dart';
import 'package:toneisle/domain/audio_project.dart';
import 'package:toneisle/domain/audio_source.dart';
import 'package:toneisle/domain/edit_command.dart';
import 'package:toneisle/domain/edit_timeline.dart';
import 'package:toneisle/domain/export_spec.dart';
import 'package:toneisle/domain/trim_range.dart';
import 'package:toneisle/infrastructure/audio_engine_channel.dart';
import 'package:toneisle/infrastructure/draft_repository.dart';
import 'package:toneisle/utils/file_naming.dart';
import 'package:toneisle/utils/time_format.dart';

void main() {
  group('时间码', () {
    test('格式化', () {
      expect(formatTimecode(0), '00:00.000');
      expect(formatTimecode(12340), '00:12.340');
      expect(formatTimecode(225200), '03:45.200');
      expect(formatTimecode(3600000 + 61234), '1:01:01.234');
      expect(formatTimecode(-5), '00:00.000');
    });

    test('解析与往返', () {
      expect(parseTimecode('01:23.456'), 83456);
      expect(parseTimecode('12.340'), 12340);
      expect(parseTimecode('12340'), 12340);
      expect(parseTimecode(formatTimecode(225200)), 225200);
      expect(parseTimecode('abc'), isNull);
      expect(parseTimecode(''), isNull);
      expect(parseTimecode('1:2:3:4'), isNull);
    });

    test('文件大小', () {
      expect(formatFileSize(0), '0 B');
      expect(formatFileSize(512), '512 B');
      expect(formatFileSize(1024 * 1024), '1.0 MB');
    });
  });

  group('TrimRange 不变量（PRD §5.3.1）', () {
    const int duration = 225200;

    test('full / isValid', () {
      final TrimRange r = TrimRange.full(duration);
      expect(r.startMs, 0);
      expect(r.endMs, duration);
      expect(r.isValid(durationMs: duration), isTrue);
    });

    test('clamp 收敛越界', () {
      expect(
        const TrimRange(startMs: -100, endMs: 999999).clamp(durationMs: duration),
        const TrimRange(startMs: 0, endMs: duration),
      );
      expect(
        const TrimRange(startMs: 500, endMs: 100).clamp(durationMs: duration),
        const TrimRange(startMs: 500, endMs: 600),
      );
    });

    test('withStart / withEnd 保持最小长度且不可交叉', () {
      final TrimRange r = const TrimRange(startMs: 1000, endMs: 5000);
      expect(r.withStart(9000, durationMs: duration).lengthMs,
          greaterThanOrEqualTo(TrimRange.minLengthMs));
      expect(r.withStart(9000, durationMs: duration).startMs, 4900);
      expect(r.withEnd(100, durationMs: duration).endMs, 1100);
      expect(r.withEnd(duration * 2, durationMs: duration).isValid(durationMs: duration), isTrue);
    });

    test('shifted 整体平移且保持时长', () {
      final TrimRange r = const TrimRange(startMs: 1000, endMs: 5000);
      final TrimRange moved = r.shifted(2000, durationMs: duration);
      expect(moved.startMs, 3000);
      expect(moved.lengthMs, r.lengthMs);
      expect(r.shifted(-99999, durationMs: duration).startMs, 0);
      expect(r.shifted(999999, durationMs: duration).endMs, duration);
    });
  });

  group('ExportSpec', () {
    ExportSpec build({WriteStrategy strategy = WriteStrategy.saveAs, String name = 'out.mp3'}) {
      return ExportSpec(
        projectId: 'p1',
        range: const TrimRange(startMs: 1000, endMs: 61000),
        format: ExportFormat.mp3,
        bitrateKbps: 192,
        strategy: strategy,
        durationMs: 225200,
        fileName: name,
      );
    }

    test('预估大小 = 时长 × 码率', () {
      expect(build().estimateSizeBytes(), (60 * 192 * 1000 / 8).round());
    });

    test('校验：文件名后缀 / 码率 / 空间', () {
      expect(build().validate(freeBytes: 1 << 30), isNull);
      expect(build(name: 'out.wav').validate(freeBytes: 1 << 30), contains('后缀'));
      expect(build(name: '').validate(freeBytes: 1 << 30), contains('文件名'));
      expect(build().validate(freeBytes: 100), contains('空间不足'));
    });

    test('格式元数据', () {
      expect(ExportFormat.aac.extension, 'm4a');
      expect(ExportFormat.wav.supportsBitrate, isFalse);
      expect(ExportFormat.mp3.mime, 'audio/mpeg');
    });

    test('序列化给原生层', () {
      final Map<String, Object?> map = build().toMap();
      expect(map['startMs'], 1000);
      expect(map['endMs'], 61000);
      expect(map['strategy'], 'saveAs');
    });
  });

  group('导出命名（PRD §5.3.2）', () {
    test('按规则生成文件名', () {
      expect(
        buildExportFileName('会议录音.mp3', ExportFormat.mp3, DateTime(2026, 12, 16, 13, 8)),
        '会议录音_剪辑_20261216_1308.mp3',
      );
    });

    test('同名冲突追加序号', () {
      expect(resolveNameConflict('a.mp3', <String>[]), 'a.mp3');
      expect(resolveNameConflict('a.mp3', <String>['a.mp3']), 'a (2).mp3');
      expect(resolveNameConflict('a.mp3', <String>['a.mp3', 'a (2).mp3']), 'a (3).mp3');
    });
  });

  group('草稿序列化与吸附（M2）', () {
    test('AudioProject JSON 往返保留源文件/选区/命令', () {
      final project = AudioProject(
        id: 'p1',
        source: AudioSource.demo(),
        range: const TrimRange(startMs: 1200, endMs: 34000),
        commands: const <EditCommand>[
          EditCommand(type: EditCommandType.gain, params: <String, num>{'db': 3}),
          EditCommand(type: EditCommandType.fadeIn),
        ],
        updatedAtMs: 1765860000000,
      );
      final AudioProject? restored = AudioProject.fromJson(project.toJson());
      expect(restored, isNotNull);
      expect(restored!.source.uri, project.source.uri);
      expect(restored.source.codec, AudioCodec.mp3);
      expect(restored.range, project.range);
      expect(restored.commands.length, 2);
      expect(restored.commands.first.params['db'], 3);
    });

    test('损坏或未来版本草稿安全返回 null', () {
      expect(AudioProject.fromJson(<String, Object?>{}), isNull);
      expect(AudioProject.fromJson(<String, Object?>{'schemaVersion': 999}), isNull);
      expect(AudioProject.fromJson(AudioProject(
        id: 'x',
        source: AudioSource.demo(),
        range: const TrimRange(startMs: 0, endMs: 1000),
      ).toJson()..['schemaVersion'] = 999), isNull);
    });

    test('滑轴吸附到 0 / 末尾，关闭后不吸附', () async {
      final ProjectController controller = ProjectController(
        engine: MockAudioEngine(),
        drafts: InMemoryDraftRepository(),
      );
      await controller.openProject(AudioSource.demo(durationMs: 10000));
      expect(controller.snap(30), 0);
      expect(controller.snap(9970), 10000);
      expect(controller.snap(5000), 5000);
      controller.setSnapEnabled(false);
      expect(controller.snap(30), 30);
      controller.dispose();
    });
  });

  group('EditTimeline（M2-b）', () {
    const int duration = 100000;

    test('无编辑指令时输出选区本身', () {
      final List<TimelineSegment> segments = EditTimeline.resolve(
        durationMs: duration,
        commands: const <EditCommand>[],
        range: const TrimRange(startMs: 1000, endMs: 5000),
      );
      expect(segments, <TimelineSegment>[const TimelineSegment(startMs: 1000, endMs: 5000)]);
      expect(EditTimeline.totalMs(segments), 4000);
    });

    test('保留选区与删除选区按顺序作用，再与导出选区求交', () {
      final List<EditCommand> commands = <EditCommand>[
        const EditCommand(
          type: EditCommandType.keepRange,
          params: <String, num>{'startMs': 2000, 'endMs': 20000},
        ),
        const EditCommand(
          type: EditCommandType.deleteRange,
          params: <String, num>{'startMs': 5000, 'endMs': 8000},
        ),
      ];
      final List<TimelineSegment> segments = EditTimeline.resolve(
        durationMs: duration,
        commands: commands,
        range: const TrimRange(startMs: 0, endMs: duration),
      );
      expect(segments, <TimelineSegment>[
        const TimelineSegment(startMs: 2000, endMs: 5000),
        const TimelineSegment(startMs: 8000, endMs: 20000),
      ]);
      expect(EditTimeline.totalMs(segments), 15000);
    });

    test('删除覆盖全部选区时返回空', () {
      final List<TimelineSegment> segments = EditTimeline.resolve(
        durationMs: duration,
        commands: const <EditCommand>[
          EditCommand(
            type: EditCommandType.deleteRange,
            params: <String, num>{'startMs': 0, 'endMs': 100000},
          ),
        ],
        range: const TrimRange(startMs: 0, endMs: 10000),
      );
      expect(segments, isEmpty);
      expect(EditTimeline.totalMs(segments), 0);
    });

    test('删除留空、保留只留圈内的块，块可以挪到新位置', () {
      final List<EditCommand> commands = <EditCommand>[
        const EditCommand(
          type: EditCommandType.deleteRange,
          params: <String, num>{'startMs': 10000, 'endMs': 40000},
        ),
        const EditCommand(
          type: EditCommandType.keepRange,
          params: <String, num>{'startMs': 0, 'endMs': 50000},
        ),
        const EditCommand(
          type: EditCommandType.move,
          params: <String, num>{
            'sourceStartMs': 40000,
            'sourceEndMs': 50000,
            'offsetMs': 20000,
          },
        ),
      ];
      expect(
        EditTimeline.layout(durationMs: duration, commands: commands),
        <TimelineBlock>[
          const TimelineBlock(sourceStartMs: 0, sourceEndMs: 10000, offsetMs: 0),
          const TimelineBlock(sourceStartMs: 40000, sourceEndMs: 50000, offsetMs: 20000),
        ],
      );
    });

    test('删除之后再保留，圈外的删除不再绘制', () {
      final List<EditCommand> commands = <EditCommand>[
        const EditCommand(
          type: EditCommandType.deleteRange,
          params: <String, num>{'startMs': 10000, 'endMs': 40000},
        ),
        const EditCommand(
          type: EditCommandType.keepRange,
          params: <String, num>{'startMs': 2000, 'endMs': 18000},
        ),
      ];
      // 删除斜纹只留在保留圈内仍被挖掉的那一段，圈外 18000–40000 不再画。
      expect(
        EditTimeline.paintSpans(durationMs: duration, commands: commands, index: 0),
        <TimelineSegment>[const TimelineSegment(startMs: 10000, endMs: 18000)],
      );
      // 保留着色避开已经删掉的区间，不和删除斜纹叠在一起。
      expect(
        EditTimeline.paintSpans(durationMs: duration, commands: commands, index: 1),
        <TimelineSegment>[const TimelineSegment(startMs: 2000, endMs: 10000)],
      );
    });

    test('分割不改变输出时间轴', () {
      final List<TimelineSegment> segments = EditTimeline.resolve(
        durationMs: duration,
        commands: const <EditCommand>[
          EditCommand(type: EditCommandType.split, params: <String, num>{'atMs': 4000}),
        ],
        range: const TrimRange(startMs: 0, endMs: 10000),
      );
      expect(segments, <TimelineSegment>[const TimelineSegment(startMs: 0, endMs: 10000)]);
    });
  });
}
