import 'package:flutter_test/flutter_test.dart';

import 'package:toneisle/domain/audio_source.dart';
import 'package:toneisle/domain/edit_command.dart';
import 'package:toneisle/domain/edit_timeline.dart';
import 'package:toneisle/domain/export_spec.dart';
import 'package:toneisle/domain/trim_range.dart';
import 'package:toneisle/utils/engine_errors.dart';
import 'package:toneisle/utils/file_naming.dart';
import 'package:toneisle/utils/time_format.dart';

/// PRD §10 验收用例中可在纯 Dart 层验证的部分（M4 稳定化）。
void main() {
  group('T-01 / T-02 格式与时间精度', () {
    test('导出格式后缀与 MIME 完整', () {
      expect(ExportFormat.mp3.extension, 'mp3');
      expect(ExportFormat.aac.extension, 'm4a');
      expect(ExportFormat.wav.extension, 'wav');
      expect(ExportFormat.aac.mime, 'audio/mp4');
      expect(ExportFormat.wav.supportsBitrate, isFalse);
      expect(ExportFormat.mp3.supportsBitrate, isTrue);
    });

    test('毫秒级时间码与最小选区约束', () {
      expect(formatTimecode(12340), '00:12.340');
      expect(parseTimecode('00:12.340'), 12340);
      expect(TrimRange.minLengthMs, 100);
      const TrimRange r = TrimRange(startMs: 1000, endMs: 1050);
      expect(r.isValid(durationMs: 225200), isFalse);
      expect(r.clamp(durationMs: 225200).lengthMs, greaterThanOrEqualTo(100));
    });
  });

  group('T-03 / T-04 导出参数与写回策略', () {
    ExportSpec build({
      WriteStrategy strategy = WriteStrategy.saveAs,
      List<Map<String, Object?>> segments = const <Map<String, Object?>>[],
    }) {
      return ExportSpec(
        projectId: 'p1',
        range: const TrimRange(startMs: 1000, endMs: 61000),
        format: ExportFormat.mp3,
        bitrateKbps: 192,
        strategy: strategy,
        durationMs: 225200,
        fileName: 'out.mp3',
        sourceUri: 'content://source.mp3',
        targetUri: strategy == WriteStrategy.overwrite ? 'content://source.mp3' : 'content://new.mp3',
        segments: segments,
      );
    }

    test('segments 参与输出时长与体积估算', () {
      final ExportSpec spec = build(segments: <Map<String, Object?>>[
        <String, Object?>{'startMs': 1000, 'endMs': 11000},
        <String, Object?>{'startMs': 30000, 'endMs': 61000},
      ]);
      expect(spec.outputDurationMs, 41000);
      expect(spec.estimateSizeBytes(), (41 * 192 * 1000 / 8).round());
    });

    test('序列化包含源 URI / 目标 URI / 结构化片段', () {
      final Map<String, Object?> map = build(strategy: WriteStrategy.overwrite).toMap();
      expect(map['sourceUri'], 'content://source.mp3');
      expect(map['targetUri'], 'content://source.mp3');
      expect(map['strategy'], 'overwrite');
      expect(map['segments'], isA<List<dynamic>>());
    });

    test('选区被删空时阻止导出', () {
      final ExportSpec spec = build(segments: <Map<String, Object?>>[
        <String, Object?>{'startMs': 1000, 'endMs': 61000},
      ]);
      expect(spec.validate(freeBytes: 1 << 30), isNull);
      final ExportSpec empty = const ExportSpec(
        projectId: 'p1',
        range: TrimRange(startMs: 1000, endMs: 61000),
        format: ExportFormat.wav,
        bitrateKbps: 192,
        strategy: WriteStrategy.saveAs,
        durationMs: 225200,
        fileName: 'out.wav',
        segments: <Map<String, Object?>>[<String, Object?>{'startMs': 1000, 'endMs': 1050}],
      );
      expect(empty.validate(freeBytes: 1 << 30), contains('已全部被删除'));
    });
  });

  group('T-05 / T-06 错误码与命名安全', () {
    test('全部错误码都有可读中文提示', () {
      for (final String code in <String>[
        'E_UNSUPPORTED_CODEC',
        'E_CORRUPT_FILE',
        'E_URI_PERMISSION',
        'E_NO_SPACE',
        'E_ENCODE_FAILED',
        'E_CANCELLED',
        'E_UNKNOWN',
      ]) {
        expect(engineErrorMessage(code), isNot(contains(code)));
        expect(engineErrorMessage(code).length, greaterThan(4));
      }
      expect(const EngineException('E_NO_SPACE').message, contains('空间'));
    });

    test('冲突命名不覆盖已有文件', () {
      final String name = buildExportFileName(
        '会议录音.mp3',
        ExportFormat.mp3,
        DateTime(2026, 12, 16, 13, 8),
      );
      expect(name, '会议录音_剪辑_20261216_1308.mp3');
      expect(resolveNameConflict(name, <String>[name]), '会议录音_剪辑_20261216_1308 (2).mp3');
      expect(formatFileSize(1024 * 1024), '1.0 MB');
    });
  });

  group('T-08 / T-09 时间轴与工程不变量', () {
    test('50 步编辑后片段始终合法且不越界', () {
      final List<EditCommand> commands = List<EditCommand>.generate(
        50,
        (int i) => EditCommand(
          type: i.isEven ? EditCommandType.deleteRange : EditCommandType.keepRange,
          params: <String, num>{'startMs': i * 1000, 'endMs': (i + 1) * 1000},
        ),
      );
      final List<TimelineSegment> segments = EditTimeline.resolve(
        durationMs: 3600000,
        commands: commands,
        range: const TrimRange(startMs: 0, endMs: 3600000),
      );
      for (final TimelineSegment s in segments) {
        expect(s.startMs, greaterThanOrEqualTo(0));
        expect(s.endMs, lessThanOrEqualTo(3600000));
        expect(s.lengthMs, greaterThanOrEqualTo(TrimRange.minLengthMs));
      }
      expect(EditTimeline.totalMs(segments), lessThanOrEqualTo(3600000));
    });

    test('AudioSource 元数据格式标签', () {
      final AudioSource source = AudioSource.demo(name: 'a.m4a', codec: AudioCodec.aac);
      expect(source.codec.label, 'AAC / M4A');
      expect(source.channelLabel, '立体声');
      expect(source.sampleRateLabel, '44.1 kHz');
    });
  });
}
