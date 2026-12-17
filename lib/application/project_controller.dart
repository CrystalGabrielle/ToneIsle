import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../domain/action_record.dart';
import '../domain/app_settings.dart';
import '../domain/audio_project.dart';
import '../domain/audio_source.dart';
import '../domain/edit_command.dart';
import '../domain/export_spec.dart';
import '../domain/snap_targets.dart';
import '../domain/trim_range.dart';
import '../infrastructure/audio_engine_channel.dart';
import '../infrastructure/draft_repository.dart';
import '../infrastructure/file_draft_repository.dart';
import '../infrastructure/file_service.dart';
import '../infrastructure/settings_repository.dart';
import '../utils/engine_errors.dart';
import '../utils/time_format.dart';

enum ExportState { idle, running, success, failure, cancelled }

/// 编辑器状态与用例编排（骨架：ChangeNotifier；M1 起可平滑迁移到 Riverpod）。
class ProjectController extends ChangeNotifier {
  ProjectController({
    required this._engine,
    NativeFileService? fileService,
    DraftRepository? drafts,
    SettingsRepository? settings,
    AppSettings? initialSettings,
  })  : _fileService = fileService ?? const NativeFileService(),
        _drafts = drafts ?? FileDraftRepository(),
        _settings = settings ?? const FileSettingsRepository(),
        _appSettings = initialSettings ?? const AppSettings() {
    _subscription = _engine.events.listen(_onEngineEvent);
  }

  final AudioEngine _engine;
  final NativeFileService _fileService;
  final DraftRepository _drafts;
  final SettingsRepository _settings;
  Timer? _saveTimer;
  AppSettings _appSettings;
  bool _snapEnabled = true;
  late final StreamSubscription<AudioEngineEvent> _subscription;

  AudioProject? _project;
  TrimRange _range = const TrimRange(startMs: 0, endMs: 0);
  int _playheadMs = 0;
  bool _playing = false;
  bool _abLoop = false;
  double _rate = 1;
  double _zoom = 1;
  int _viewportStartMs = 0;
  List<double> _peaks = const <double>[];
  bool _loading = false;
  final List<EditCommand> _undo = <EditCommand>[];
  final List<EditCommand> _redo = <EditCommand>[];
  ActionRecord? _lastAction;
  final List<ActionRecord> _actionHistory = <ActionRecord>[];

  ExportState _exportState = ExportState.idle;
  double _exportProgress = 0;
  String _exportMessage = '';
  String _exportErrorCode = '';

  NativeFileService get fileService => _fileService;
  /// 多轨页复用同一个引擎实例，避免 EventChannel 重复注册 handler。
  AudioEngine get engine => _engine;
  bool get snapEnabled => _snapEnabled;
  AppSettings get settings => _appSettings;

  /// 启动后载入持久化设置；读失败时保持默认值（PRD §6.3）。
  Future<void> loadSettings() async {
    _appSettings = await _settings.load();
    _snapEnabled = _appSettings.snapEnabled;
    notifyListeners();
  }

  Future<void> updateSettings(AppSettings value) async {
    if (_appSettings == value) return;
    _appSettings = value;
    _snapEnabled = value.snapEnabled;
    notifyListeners();
    await _settings.save(value);
  }

  AudioProject? get project => _project;
  AudioSource? get source => _project?.source;
  TrimRange get range => _range;
  int get durationMs => _project?.source.durationMs ?? 0;
  int get playheadMs => _playheadMs;
  bool get playing => _playing;
  bool get abLoop => _abLoop;
  double get rate => _rate;
  double get zoom => _zoom;
  int get viewportStartMs => _viewportStartMs;
  double get visibleMs => _zoom <= 0 ? durationMs.toDouble() : durationMs / _zoom;
  List<double> get peaks => _peaks;
  bool get loading => _loading;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  List<EditCommand> get commands => _project?.commands ?? const <EditCommand>[];
  /// 最近一次操作，用于顶部反馈条（PRD §16.1）。
  ActionRecord? get lastAction => _lastAction;
  List<ActionRecord> get actionHistory => List<ActionRecord>.unmodifiable(_actionHistory);
  ExportState get exportState => _exportState;
  double get exportProgress => _exportProgress;
  String get exportMessage => _exportMessage;
  String get exportErrorCode => _exportErrorCode;

  /// SAF 选择后：先探测元数据再打开工程，异常交由 UI 显示中文提示。
  Future<void> openProjectFromUri(String uri) async {
    final AudioSource source = await _engine.probe(uri);
    await openProject(source);
  }

  void setSnapEnabled(bool value) {
    if (_snapEnabled == value && _appSettings.snapEnabled == value) return;
    unawaited(updateSettings(_appSettings.copyWith(snapEnabled: value)));
  }

  /// 所有可吸附的时间锚点（PRD §17.1）：起止、播放头、选区边界、各编辑区间。
  ///
  /// [ignore] 排除正在拖动的那个对象自身，避免吸附到自己无法离开。
  List<int> snapTargets({int ignore = -1}) {
    final List<int> targets = <int>[
      0,
      durationMs,
      _playheadMs,
      _range.startMs,
      _range.endMs,
    ];
    for (final EditCommand command in commands) {
      final int? start = command.params['startMs']?.round();
      final int? end = command.params['endMs']?.round();
      if (start != null) targets.add(start);
      if (end != null) targets.add(end);
    }
    return targets.where((int t) => t != ignore).toList();
  }

  /// 吸附阈值按当前可见时长换算（约 1/40 视窗宽），限制在 50ms~15s，
  /// 长音频整段可见时仍能对齐到编辑片段与选区边界。
  int get snapThresholdMs =>
      (visibleMs / 40).clamp(50.0, 15000.0).round();

  /// 吸附到 0 / 时长末尾 / 播放头 / 选区边界 / 所有编辑区间（PRD §5.3.1、§17.1）。
  int snap(int ms, {int ignore = -1}) => snapTime(
        ms,
        anchors: snapTargets(ignore: ignore),
        thresholdMs: _snapEnabled ? snapThresholdMs : -1,
        ignore: ignore,
        minMs: 0,
        maxMs: durationMs,
      );

  /// 试听条吸附：可以和选区边界、编辑片段对齐，但不吸附到播放头自身。
  int snapPlayhead(int ms) =>
      _snapEnabled ? snap(ms, ignore: _playheadMs) : ms;

  /// 拖动/点击试听条：开启磁吸时对齐，关闭后保持精确坐标。
  void movePlayhead(int ms) => setPlayhead(snapPlayhead(ms));

  Future<List<AudioProject>> recentDrafts() => _drafts.recent();

  Future<void> deleteDraft(String id) => _drafts.remove(id);

  /// 「保存」= 保存工程草稿，不改动任何音频文件（PRD §5.2）。
  Future<void> saveDraft() async {
    final AudioProject? p = _project;
    if (p == null) return;
    await _drafts.save(p);
    _project = p.copyWith(dirty: false);
    notifyListeners();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), () => unawaited(saveDraft()));
  }

  /// 恢复草稿：源文件、选区与编辑历史全部还原（PRD §5.2.3）。
  Future<void> resumeDraft(AudioProject draft) async {
    await openProject(draft.source);
    final TrimRange range = draft.range.clamp(durationMs: durationMs);
    _range = range;
    _undo
      ..clear()
      ..addAll(draft.commands);
    _redo.clear();
    _project = draft.copyWith(range: range, dirty: false);
    notifyListeners();
  }

  /// 打开一个音频并加载波形峰值。
  Future<void> openProject(AudioSource source) async {
    _loading = true;
    _exportState = ExportState.idle;
    notifyListeners();
    final TrimRange full = TrimRange.full(source.durationMs).clamp(durationMs: source.durationMs);
    _project = AudioProject(
      id: 'p_${source.uri.hashCode}',
      source: source,
      range: full,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _range = full;
    _playheadMs = 0;
    _playing = false;
    _zoom = 1;
    _viewportStartMs = 0;
    _undo.clear();
    _redo.clear();
    _lastAction = null;
    _actionHistory.clear();
    _peaks = await _engine.peaks(source.uri, 600, full);
    _loading = false;
    notifyListeners();
    _scheduleSave();
  }

  void setRange(TrimRange value) {
    final TrimRange next = value.clamp(durationMs: durationMs);
    if (next == _range) return;
    _range = next;
    _project = _project?.copyWith(range: next, dirty: true);
    notifyListeners();
    _scheduleSave();
  }

  void setPlayhead(int ms) {
    final int next = ms.clamp(0, durationMs).toInt();
    if (next == _playheadMs) return;
    _playheadMs = next;
    unawaited(_engine.seek(next));
    notifyListeners();
  }

  void togglePlay() {
    setPlaying(!_playing);
  }

  void setPlaying(bool value) {
    if (_playing == value) return;
    _playing = value;
    final AudioSource? src = source;
    if (src != null) {
      if (value) {
        // 一律从试听条（播放头）位置开始：播放头落在选区内时听完整选区，
        // 落在选区之后则继续听到文件末尾（PRD §17.4）。
        final int end =
            _playheadMs < _range.endMs ? _range.endMs : durationMs;
        unawaited(_engine.play(
          uri: src.uri,
          startMs: _playheadMs,
          endMs: math.max(end, _playheadMs + 100),
          rate: _rate,
          abLoop: _abLoop,
        ));
      } else {
        unawaited(_engine.pause());
      }
    }
    notifyListeners();
  }

  /// 「试听选区」：把试听条移到选区起点后开始播放（PRD §17.4）。
  void playSelection() {
    setPlayhead(_range.startMs);
    // 正在播放时也要从头重播选区，而不是保持当前播放进度。
    if (_playing) {
      unawaited(_engine.pause());
      _playing = false;
    }
    setPlaying(true);
  }

  void setRate(double value) {
    _rate = value;
    notifyListeners();
  }

  void toggleAbLoop() {
    _abLoop = !_abLoop;
    notifyListeners();
  }

  /// 缩放时保持焦点时间不变，并收敛视窗起点（PRD §5.5）。
  void zoomTo(double zoom, int viewportStartMs) {
    final double nextZoom = zoom.clamp(1, 64).toDouble();
    final int maxStart = (durationMs - (durationMs / nextZoom)).round().clamp(0, durationMs).toInt();
    final int nextStart = viewportStartMs.clamp(0, maxStart).toInt();
    if (nextZoom == _zoom && nextStart == _viewportStartMs) return;
    _zoom = nextZoom;
    _viewportStartMs = nextStart;
    notifyListeners();
  }

  void setViewportStart(int ms) {
    zoomTo(_zoom, ms);
  }

  /// 把任意界面动作登记成可见反馈（对话框取消、全选、取消选区等）。
  void noteAction(ActionRecord record) {
    _lastAction = record;
    _actionHistory.add(record);
    if (_actionHistory.length > 40) _actionHistory.removeAt(0);
    notifyListeners();
  }

  void dismissAction() {
    if (_lastAction == null) return;
    _lastAction = null;
    notifyListeners();
  }

  ActionRecord _actionOf(EditCommand command) {
    final ActionKind kind = switch (command.type) {
      EditCommandType.deleteRange => ActionKind.delete,
      EditCommandType.mute => ActionKind.mute,
      EditCommandType.keepRange => ActionKind.keep,
      EditCommandType.gain => ActionKind.gain,
      EditCommandType.fadeIn => ActionKind.fadeIn,
      EditCommandType.fadeOut => ActionKind.fadeOut,
      EditCommandType.split => ActionKind.split,
      EditCommandType.copyPaste => ActionKind.paste,
      EditCommandType.move => ActionKind.paste,
      EditCommandType.append => ActionKind.add,
    };
    final int? start = command.params['startMs']?.round();
    final int? end = command.params['endMs']?.round();
    final num? db = command.params['db'];
    final num? seconds = command.params['seconds'];
    final String detail = db != null
        ? '${db > 0 ? '+' : ''}${db.toStringAsFixed(0)} dB'
        : seconds != null
            ? '${seconds.toStringAsFixed(1)} 秒'
            : (start != null && end != null
                ? '${formatTimecode(start)} → ${formatTimecode(end)}'
                : '');
    return ActionRecord(
      kind: kind,
      title: command.type == EditCommandType.move ? '已移动音频块' : '已${kind.label}',
      detail: detail,
      startMs: start,
      endMs: end,
      undoable: true,
    );
  }

  /// 把一块音频滑到时间轴上的新位置。源内区间不变。
  void placeBlock({
    required int sourceStartMs,
    required int sourceEndMs,
    required int offsetMs,
  }) {
    final int length = sourceEndMs - sourceStartMs;
    final int offset = offsetMs.clamp(0, math.max(0, durationMs - length)).toInt();
    applyCommand(EditCommand(
      type: EditCommandType.move,
      params: <String, num>{
        'sourceStartMs': sourceStartMs,
        'sourceEndMs': sourceEndMs,
        'offsetMs': offset,
        'startMs': offset,
        'endMs': offset + length,
      },
    ));
  }

  void applyCommand(EditCommand command) {
    _undo.add(command);
    _redo.clear();
    noteAction(_actionOf(command));
    _syncCommands();
  }

  void undo() {
    if (_undo.isEmpty) return;
    final EditCommand removed = _undo.removeLast();
    _redo.add(removed);
    noteAction(const ActionRecord(kind: ActionKind.undo, title: '已撤销', detail: '上一步编辑已取消'));
    _syncCommands();
  }

  void redo() {
    if (_redo.isEmpty) return;
    final EditCommand restored = _redo.removeLast();
    _undo.add(restored);
    noteAction(const ActionRecord(kind: ActionKind.redo, title: '已重做', detail: '恢复上一步编辑'));
    _syncCommands();
  }

  /// 删除编辑清单中的单条指令（非破坏式，导出结果立即变化）。
  void removeCommandAt(int index) {
    if (index < 0 || index >= _undo.length) return;
    final EditCommand removed = _undo.removeAt(index);
    _redo.clear();
    noteAction(ActionRecord(
      kind: ActionKind.remove,
      title: '已移除「${_actionOf(removed).kind.label}」',
      detail: '该编辑指令不再生效',
    ));
    _syncCommands();
  }

  void clearCommands() {
    if (_undo.isEmpty) return;
    _undo.clear();
    _redo.clear();
    noteAction(const ActionRecord(kind: ActionKind.clearSelection, title: '已清空编辑清单'));
    _syncCommands();
  }

  void _syncCommands() {
    _project = _project?.copyWith(
      commands: List<EditCommand>.unmodifiable(_undo),
      dirty: true,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    notifyListeners();
    _scheduleSave();
  }

  /// 导出选区。写回策略由 [ExportSpec.strategy] 决定，覆盖需 UI 二次确认。
  Future<void> export(ExportSpec spec) async {
    _exportState = ExportState.running;
    _exportProgress = 0;
    _exportMessage = '';
    _exportErrorCode = '';
    notifyListeners();
    try {
      final String resultUri = await _engine.export(spec);
      if (_exportState == ExportState.cancelled) return;
      if (resultUri.isEmpty) {
        _exportState = ExportState.failure;
        _exportMessage = '导出失败，请重试或更换格式';
      } else {
        _exportState = ExportState.success;
        _exportMessage = resultUri;
        _project = _project?.copyWith(
          dirty: false,
          backupUri: spec.strategy == WriteStrategy.overwrite ? spec.targetUri : null,
        );
      }
    } on Object catch (error) {
      _exportState = ExportState.failure;
      _exportErrorCode = error is EngineException ? error.code : 'E_UNKNOWN';
      _exportMessage = error is EngineException ? error.message : '导出失败：$error';
    }
    notifyListeners();
  }

  void cancelExport() {
    if (_exportState != ExportState.running) return;
    _exportState = ExportState.cancelled;
    unawaited(_engine.cancel('mock-task'));
    notifyListeners();
  }

  /// 覆盖后一键恢复原始文件（PRD §5.2.2 规则 5）。
  Future<void> restoreBackup() async {
    final String id = _project?.id ?? '';
    if (id.isEmpty) return;
    await _engine.restoreBackup(id);
    _project = _project?.copyWith(clearBackup: true);
    notifyListeners();
  }

  void resetExportState() {
    _exportState = ExportState.idle;
    _exportProgress = 0;
    _exportMessage = '';
    notifyListeners();
  }

  void _onEngineEvent(AudioEngineEvent event) {
    switch (event.type) {
      case AudioEngineEventType.exportProgress:
        _exportProgress = event.progress.clamp(0, 1).toDouble();
      case AudioEngineEventType.playhead:
        _playheadMs = event.playheadMs.clamp(0, durationMs).toInt();
      case AudioEngineEventType.exportDone:
        _exportProgress = 1;
      case AudioEngineEventType.exportError:
        if (event.message == 'E_CANCELLED') {
          _exportState = ExportState.cancelled;
        }
      case AudioEngineEventType.peaksProgress:
        break;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
