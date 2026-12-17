import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:toneisle/application/mix_controller.dart';
import 'package:toneisle/application/project_controller.dart';
import 'package:toneisle/domain/action_record.dart';
import 'package:toneisle/domain/app_settings.dart';
import 'package:toneisle/domain/audio_source.dart';
import 'package:toneisle/domain/edit_command.dart';
import 'package:toneisle/domain/trim_range.dart';
import 'package:toneisle/infrastructure/audio_engine_channel.dart';
import 'package:toneisle/infrastructure/draft_repository.dart';
import 'package:toneisle/infrastructure/mix_draft_repository.dart';
import 'package:toneisle/presentation/editor/widgets/selection_actions.dart';
import 'package:toneisle/presentation/widgets/action_feedback.dart';
import 'package:toneisle/utils/layout.dart';

class _Engine extends MockAudioEngine {
  @override
  Future<AudioSource> probe(String uri) async => _source(uri);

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

ProjectController _controller() => ProjectController(
      engine: _Engine(),
      drafts: InMemoryDraftRepository(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('操作记录带时间范围与时长标签', () {
    const ActionRecord record = ActionRecord(
      kind: ActionKind.delete,
      title: '已删除选区',
      detail: '可在编辑清单撤销',
      startMs: 1000,
      endMs: 4000,
      undoable: true,
    );
    expect(record.hasRange, isTrue);
    expect(record.rangeLabel, '00:01.000 → 00:04.000');
    expect(record.durationLabel, '00:03.000');
    expect(record.undoable, isTrue);
    expect(ActionKind.delete.destructive, isTrue);
    expect(ActionKind.cancel.reversible, isFalse);
  });

  test('单轨指令、撤销、重做、移除与清空都产生可见反馈', () async {
    final ProjectController c = _controller();
    await c.openProject(_source('a'));
    c.setRange(const TrimRange(startMs: 1000, endMs: 4000));
    c.applyCommand(const EditCommand(
      type: EditCommandType.deleteRange,
      params: <String, num>{'startMs': 1000, 'endMs': 4000},
    ));
    expect(c.commands.length, 1);
    expect(c.lastAction?.kind, ActionKind.delete);
    expect(c.lastAction?.undoable, isTrue);
    expect(c.actionHistory.length, 1);

    c.undo();
    expect(c.commands, isEmpty);
    expect(c.lastAction?.kind, ActionKind.undo);
    c.redo();
    expect(c.lastAction?.kind, ActionKind.redo);
    expect(c.commands.length, 1);
    c.removeCommandAt(0);
    expect(c.commands, isEmpty);
    expect(c.lastAction?.kind, ActionKind.remove);
    c.applyCommand(const EditCommand(type: EditCommandType.gain, params: <String, num>{'db': 3}));
    c.clearCommands();
    expect(c.commands, isEmpty);
    c.dismissAction();
    expect(c.lastAction, isNull);
    c.dispose();
  });

  testWidgets('删除选区二次确认、取消与撤销入口', (WidgetTester tester) async {
    final ProjectController c = _controller();
    await c.openProject(_source('a'));
    c.setRange(const TrimRange(startMs: 1000, endMs: 4000));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: SelectionActionBar(controller: c))),
    ));
    await tester.tap(find.text('删除选区'));
    await tester.pumpAndSettle();
    expect(find.text('删除这一段选区？'), findsOneWidget);
    expect(find.text('≈ 00:07.000'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(c.commands, isEmpty);
    expect(c.lastAction?.kind, ActionKind.cancel);

    await tester.tap(find.text('删除选区'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除选区').last);
    await tester.pumpAndSettle();
    expect(c.commands.length, 1);
    expect(c.lastAction?.kind, ActionKind.delete);
    expect(find.text('撤销'), findsOneWidget); // SnackBar 撤销动作
    c.dispose();
  });

  testWidgets('操作反馈条显示类型、范围与撤销', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ActionFeedbackBanner(
          action: const ActionRecord(
            kind: ActionKind.mute,
            title: '已静音选区内 2 处内容',
            detail: '00:01.000 → 00:04.000',
            startMs: 1000,
            endMs: 4000,
            undoable: true,
          ),
          canUndo: true,
          onUndo: () {},
          onDismiss: () {},
        ),
      ),
    ));
    expect(find.text('已静音选区内 2 处内容'), findsOneWidget);
    expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
  });

  test('屏幕方向设置往返与旧版草稿兼容', () {
    const AppSettings settings = AppSettings(orientation: AppOrientation.landscape);
    expect(AppSettings.fromJson(settings.toJson()).orientation,
        AppOrientation.landscape);
    expect(
      AppSettings.fromJson(<String, Object?>{
        'schemaVersion': 1,
        'defaultBitrate': 192,
      }).orientation,
      AppOrientation.system,
    );
    expect(AppSettings.fromJson(<String, Object?>{'schemaVersion': 99}).orientation,
        AppOrientation.system);
  });

  testWidgets('手机横屏判定不把平板/测试视窗误判为横屏', (WidgetTester tester) async {
    Future<bool> check(Size size) async {
      bool? result;
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(size: size),
        child: Builder(builder: (BuildContext context) {
          result = isPhoneLandscape(context);
          return const SizedBox.shrink();
        }),
      ));
      return result!;
    }

    expect(await check(const Size(1200, 540)), isTrue);
    expect(await check(const Size(400, 900)), isFalse);
    expect(await check(const Size(800, 600)), isFalse);
  });

  test('多轨缩放/定位与操作反馈状态', () async {
    final MixController c = MixController(
      engine: _Engine(),
      drafts: InMemoryMixDraftRepository(),
    );
    expect(await c.addFromUri('content://demo/a'), isNull);
    // 第一条音轨会自动适配视窗，已经用掉一次定位序号。
    expect(c.focusSeq, 1);
    c.setViewportMs(5000);
    expect(c.viewportMs, 5000);
    c.setZoom(4);
    expect(c.zoom, 4);
    c.focusOn(3000);
    expect(c.focusSeq, 2);
    expect(c.focusMs, 3000);
    expect(c.viewportAnchorMs, 3000);
    expect(c.lastAction?.kind, ActionKind.zoom);
    c.noteAction(ActionKind.cancel, '已取消删除选区', detail: '未做任何修改');
    expect(c.lastAction?.kind, ActionKind.cancel);
    expect(c.message, '已取消删除选区');
    c.setSelection(1000, 4000);
    c.deleteSelection();
    expect(c.lastAction?.kind, ActionKind.delete);
    expect(c.lastAction?.hasRange, isTrue);
    c.undo();
    expect(c.lastAction?.kind, ActionKind.undo);
    c.clearSelection();
    expect(c.lastAction?.kind, ActionKind.selectAll);
    c.dispose();
  });
}
