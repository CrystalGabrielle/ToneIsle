import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../application/project_controller.dart' show ExportState;
import '../domain/action_record.dart';
import '../domain/audio_source.dart';
import '../domain/export_spec.dart';
import '../domain/mix_clip.dart';
import '../domain/mix_project.dart';
import '../domain/mix_track.dart';
import '../domain/snap_targets.dart';
import '../domain/trim_range.dart';
import '../infrastructure/audio_engine_channel.dart';
import '../infrastructure/file_service.dart';
import '../infrastructure/mix_draft_repository.dart';
import '../utils/engine_errors.dart' show engineErrorMessage;

/// 多轨合成的用例编排（PRD §14、§14.6）：
/// 轨道与片段编辑、时间选区、缩放/吸附、撤销重做、波形、试听、混音导出、草稿自动保存。
class MixController extends ChangeNotifier {
  /// 录音永远写入这一条音轨，再次录制会替换它，不会新开一条。
  static const String recordTrackId = 'track_record';

  MixController({
    required this.engine,
    NativeFileService? fileService,
    MixDraftRepository? drafts,
  }) : _fileService = fileService ?? const NativeFileService(),
       _drafts = drafts ?? const FileMixDraftRepository() {
    _subscription = engine.events.listen(_onEngineEvent);
  }

  final AudioEngine engine;
  final NativeFileService _fileService;
  final MixDraftRepository _drafts;
  late final StreamSubscription<AudioEngineEvent> _subscription;
  Timer? _saveTimer;

  MixProject _project = const MixProject(id: 'mix_current');
  final Map<String, List<double>> _peaks = <String, List<double>>{};
  final Map<String, List<double>> _clipPeaks = <String, List<double>>{};
  final List<MixProject> _undoStack = <MixProject>[];
  final List<MixProject> _redoStack = <MixProject>[];
  final List<_CopiedClip> _clipboard = <_CopiedClip>[];
  bool _gestureActive = false;
  bool _loading = false;
  bool _busy = false;
  bool _previewing = false;
  /// 最近一次混音试听的本地文件，供「试听选区」直接跳转，避免重复渲染。
  String _previewPath = '';
  String _messageText = '';
  ActionRecord? _lastAction;
  final List<ActionRecord> _actionHistory = <ActionRecord>[];
  int _playheadMs = 0;
  double _zoom = 1;

  /// 视窗左端对应的时间（缩放/定位锚点），由时间轴平移与定位动作更新。
  int _viewportAnchorMs = 0;

  /// 时间轴报告的当前视窗可见毫秒数（纯视图状态，不触发重建）。
  double _viewportMs = 12000;

  /// 一次性定位请求：时间轴监听序号变化后把视窗滚到目标时间。
  int _focusMs = 0;
  int _focusSeq = 0;
  bool _snap = true;
  TrimRange _selection = const TrimRange(startMs: 0, endMs: 0);
  /// 为 true 时选区跟着全部内容走；用户改过选区后不再自动撑开。
  bool _selectionFollowsContent = true;
  String _selectedClipId = '';
  String _selectedTrackId = '';
  ExportState _exportState = ExportState.idle;
  double _exportProgress = 0;
  String _exportMessage = '';
  String _exportErrorCode = '';

  NativeFileService get fileService => _fileService;
  List<MixTrack> get tracks => _project.tracks;
  int get outputDurationMs => _project.outputDurationMs;
  int get clipCount => _project.clipCount;
  bool get loading => _loading;
  bool get busy => _busy;
  bool get previewing => _previewing;
  String get message => _messageText;

  /// 最近一次操作（结构化），驱动反馈条与操作历史（PRD §16.1）。
  ActionRecord? get lastAction => _lastAction;
  List<ActionRecord> get actionHistory =>
      List<ActionRecord>.unmodifiable(_actionHistory);
  int get viewportAnchorMs => _viewportAnchorMs;
  double get viewportMs => _viewportMs;
  int get focusMs => _focusMs;
  int get focusSeq => _focusSeq;
  int get playheadMs => _playheadMs;
  double get zoom => _zoom;
  bool get snap => _snap;
  TrimRange get selection => _selection;
  bool get hasSelection => _selection.lengthMs >= MixClip.minLengthMs;
  String get selectedClipId => _selectedClipId;
  String get selectedTrackId => _selectedTrackId;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  bool get hasClipboard => _clipboard.isNotEmpty;
  /// 用户点选过的音轨。不会把第一条未选中的音轨当成当前轨。
  bool get hasExplicitTrack => _explicitTrackId() != null;
  bool get canExport =>
      tracks.isNotEmpty && outputDurationMs >= 100 && clipCount > 0;
  ExportState get exportState => _exportState;
  double get exportProgress => _exportProgress;
  String get exportMessage => _exportMessage;
  String get exportErrorCode => _exportErrorCode;

  List<double> peaksOf(String id) => _peaks[id] ?? const <double>[];

  /// 自带源文件的片段用自己的波形，其余片段用音轨波形。
  List<double> peaksFor(MixTrack track, MixClip clip) =>
      clip.sourceUri == null ? peaksOf(track.id) : (_clipPeaks[clip.id] ?? const <double>[]);

  /// 当前选中的片段（找不到时返回 null）。
  MixClip? get selectedClip {
    for (final MixTrack track in tracks) {
      for (final MixClip clip in track.clips) {
        if (clip.id == _selectedClipId) return clip;
      }
    }
    return null;
  }

  MixTrack? get selectedTrack {
    for (final MixTrack track in tracks) {
      if (track.id == _selectedTrackId) return track;
      for (final MixClip clip in track.clips) {
        if (clip.id == _selectedClipId) return track;
      }
    }
    return tracks.isEmpty ? null : tracks.first;
  }

  // ---------- 视图状态 ----------

  void setPlayhead(int ms) {
    final int next = ms
        .clamp(0, math.max(outputDurationMs + 10000, 1000))
        .toInt();
    if (next == _playheadMs) return;
    _playheadMs = next;
    notifyListeners();
  }

  void setSelection(int startMs, int endMs) {
    _selectionFollowsContent = false;
    final int limit = math.max(outputDurationMs + 10000, 1000);
    final int a = startMs.clamp(0, limit).toInt();
    final int b = endMs.clamp(0, limit).toInt();
    final TrimRange next = TrimRange(
      startMs: a < b ? a : b,
      endMs: a < b ? b : a,
    );
    if (next == _selection) return;
    _selection = next;
    notifyListeners();
  }

  void clearSelection() {
    _selectionFollowsContent = true;
    _syncContentSelection();
    if (!hasSelection) {
      noteAction(ActionKind.clearSelection, '已清除选区', detail: '当前没有音频');
    } else {
      noteAction(
        ActionKind.selectAll,
        '已恢复为全部选区',
        detail: '${_timecode(_selection.startMs)} → ${_timecode(_selection.endMs)}',
      );
    }
    notifyListeners();
  }

  /// 全部片段在时间轴上的外包范围。没有片段时返回 null。
  TrimRange? _contentSelection() {
    int start = 1 << 30;
    int end = 0;
    for (final MixTrack track in _project.tracks) {
      for (final MixClip clip in track.clips) {
        if (clip.offsetMs < start) start = clip.offsetMs;
        if (clip.endMs > end) end = clip.endMs;
      }
    }
    if (end - start < MixClip.minLengthMs) return null;
    return TrimRange(startMs: start, endMs: end);
  }

  /// 还没有用户选区时，用全部内容作为选区。
  void _syncContentSelection() {
    if (!_selectionFollowsContent && hasSelection) return;
    final TrimRange? next = _contentSelection();
    _selectionFollowsContent = true;
    _selection = next ?? const TrimRange(startMs: 0, endMs: 0);
  }

  void selectAll() {
    final String? trackId = _explicitTrackId();
    if (trackId == null) {
      _message = '请先点选音轨';
      notifyListeners();
      return;
    }
    final MixTrack track =
        _project.tracks.firstWhere((MixTrack t) => t.id == trackId);
    if (track.clips.isEmpty) {
      _message = '这条音轨没有片段';
      notifyListeners();
      return;
    }
    int start = track.clips.first.offsetMs;
    int end = track.clips.first.endMs;
    for (final MixClip clip in track.clips) {
      if (clip.offsetMs < start) start = clip.offsetMs;
      if (clip.endMs > end) end = clip.endMs;
    }
    setSelection(start, end);
    noteAction(
      ActionKind.selectAll,
      '已全选当前音轨',
      detail:
          '${_timecode(_selection.startMs)} → ${_timecode(_selection.endMs)}',
    );
    notifyListeners();
  }

  void setZoom(double value) {
    final double next = value.clamp(0.02, 16).toDouble();
    if (next == _zoom) return;
    _zoom = next;
    notifyListeners();
  }

  /// 时间轴平移时同步视窗左端时间，作为缩放锚点（不触发重建，避免滚动回环）。
  void setViewportAnchor(int ms) {
    _viewportAnchorMs = ms.clamp(0, 1 << 31).toInt();
  }

  /// 时间轴报告视窗可见时长，供「适应窗口 / 缩放到选区」计算倍率。
  void setViewportMs(double ms) {
    if (ms > 0) _viewportMs = ms;
  }

  /// 把视窗中心对准某个时间（播放头 / 选区中心 / 起点），时间轴按序号消费一次。
  void focusOn(int ms, {bool announce = true}) {
    _focusMs = ms.clamp(0, math.max(outputDurationMs + 10000, 1000)).toInt();
    _focusSeq++;
    _viewportAnchorMs = _focusMs;
    if (announce) {
      noteAction(ActionKind.zoom, '视图已定位到 ${_timecode(_focusMs)}');
    }
    notifyListeners();
  }

  void setSnap(bool value) {
    if (_snap == value) return;
    _snap = value;
    notifyListeners();
  }

  /// 吸附到片段边界 / 选区边界 / 播放头 / 100ms 网格（PRD §14.6、§17.1）。
  ///
  /// 阈值按当前缩放换算成固定屏幕距离（约 12px），放大后更精确、缩小后
  /// 仍能把不同轨的片段边缘对齐；网格回落使任意位置也落在整数刻度上。
  List<int> snapTargets({int ignore = -1}) {
    final List<int> targets = <int>[
      0,
      outputDurationMs,
      _playheadMs,
      _selection.startMs,
      _selection.endMs,
    ];
    for (final MixTrack track in tracks) {
      for (final MixClip clip in track.clips) {
        targets.add(clip.offsetMs);
        targets.add(clip.endMs);
      }
    }
    return targets.where((int t) => t != ignore).toList();
  }

  int get snapThresholdMs =>
      (12 / (0.02 * _zoom)).round().clamp(20, 15000);

  int snapMs(int ms, {int ignore = -1}) => snapTime(
        ms,
        anchors: snapTargets(ignore: ignore),
        thresholdMs: _snap ? snapThresholdMs : -1,
        gridMs: _snap ? 100 : 0,
        ignore: ignore,
      );

  /// 试听条吸附：优先与选区起止、片段边界对齐，但不吸附到播放头自身。
  int snapPlayhead(int ms) => _snap ? snapMs(ms, ignore: _playheadMs) : ms;

  /// 拖动/点击试听条：磁吸开启时对齐，关闭后可自由调整位置。
  void movePlayhead(int ms) => setPlayhead(snapPlayhead(ms));

  /// 拖拽/滑杆连续修改前调用：整段手势只记录一次撤销点。
  void beginGesture() {
    if (_gestureActive) return;
    _gestureActive = true;
    _pushUndo();
  }

  void endGesture() {
    _gestureActive = false;
  }

  // ---------- 轨道与片段编辑 ----------

  /// 进入多轨页时丢弃上次工程，从空白时间轴重新开始。
  Future<void> startFresh() async {
    _loading = true;
    notifyListeners();
    _saveTimer?.cancel();
    _peaks.clear();
    _clipPeaks.clear();
    _clipboard.clear();
    _undoStack.clear();
    _redoStack.clear();
    _previewPath = '';
    _resetView();
    _project = const MixProject(id: 'mix_current');
    await _drafts.clear();
    _loading = false;
    notifyListeners();
  }

  /// 读回已保存的多轨草稿；草稿损坏时静默降级为空工程。
  Future<void> restore() async {
    _loading = true;
    notifyListeners();
    final MixProject? draft = await _drafts.load();
    _project = draft ?? const MixProject(id: 'mix_current');
    _peaks.clear();
    _clipPeaks.clear();
    _undoStack.clear();
    _redoStack.clear();
    for (final MixTrack track in _project.tracks) {
      await _loadPeaks(track);
      for (final MixClip clip in track.clips) {
        await _loadClipPeaks(clip);
      }
    }
    _selectionFollowsContent = true;
    _syncContentSelection();
    _loading = false;
    notifyListeners();
  }

  Future<void> _loadPeaks(MixTrack track) async {
    try {
      _peaks[track.id] = await engine.peaks(
        track.source.uri,
        200,
        TrimRange.full(track.source.durationMs),
      );
    } on Object {
      _peaks[track.id] = const <double>[];
    }
  }

  Future<void> _loadClipPeaks(MixClip clip) async {
    final String? uri = clip.sourceUri;
    final int? duration = clip.mediaDurationMs;
    if (uri == null || duration == null) return;
    try {
      _clipPeaks[clip.id] = await engine.peaks(uri, 200, TrimRange.full(duration));
    } on Object {
      _clipPeaks[clip.id] = const <double>[];
    }
  }

  /// SAF 选择 → 探测 → 加入新音轨（含一个完整片段）。
  Future<String?> addFromUri(String uri) async {
    if (_project.tracks.length >= MixProject.maxTracks) {
      return '最多支持 ${MixProject.maxTracks} 条音轨';
    }
    if (_project.tracks.any((MixTrack t) => t.source.uri == uri)) {
      return '该音频已在音轨列表中';
    }
    _busy = true;
    notifyListeners();
    try {
      final source = await engine.probe(uri);
      if (source.durationMs < TrimRange.minLengthMs) return '音频太短，无法加入音轨';
      final bool firstTrack = _project.tracks.isEmpty;
      final MixTrack track = MixTrack(
        id: 't_${DateTime.now().microsecondsSinceEpoch}',
        source: source,
        offsetMs: 0,
        trim: TrimRange.full(source.durationMs),
      );
      await _loadPeaks(track);
      _mutate(
        List<MixTrack>.unmodifiable(<MixTrack>[..._project.tracks, track]),
      );
      _selectedTrackId = track.id;
      _selectedClipId = track.clips.first.id;
      // 删光后再添加时，旧缩放和视窗还停在上一条音轨上，时间轴会被挤成一条缝。
      if (firstTrack) _fitToContent();
      _message = '已添加「${source.displayName}」，拖动片段可调整位置';
      return null;
    } on PlatformException catch (error) {
      return error.code.startsWith('E_')
          ? engineErrorMessage(error.code)
          : '导入失败';
    } on Object catch (error) {
      return '导入失败：$error';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 把一段录音写到固定音轨，片段起点是 [offsetMs]（调用方传入试听条位置）。
  Future<String?> recordOntoFixedTrack(String uri, {required int offsetMs}) async {
    final bool exists =
        _project.tracks.any((MixTrack t) => t.id == recordTrackId);
    if (!exists && _project.tracks.length >= MixProject.maxTracks) {
      return '最多支持 ${MixProject.maxTracks} 条音轨';
    }
    _busy = true;
    notifyListeners();
    try {
      final AudioSource probed = await engine.probe(uri);
      if (probed.durationMs < TrimRange.minLengthMs) return '音频太短，无法加入音轨';
      final AudioSource source = AudioSource(
        uri: probed.uri,
        displayName: '录音',
        durationMs: probed.durationMs,
        sampleRate: probed.sampleRate,
        channels: probed.channels,
        codec: probed.codec,
        sizeBytes: probed.sizeBytes,
        bitrateKbps: probed.bitrateKbps,
      );
      final int at = offsetMs.clamp(0, 1 << 30).toInt();
      final MixClip clip = MixClip(
        id: _newClipId(),
        sourceStartMs: 0,
        sourceEndMs: source.durationMs,
        offsetMs: at,
        sourceUri: source.uri,
        mediaDurationMs: source.durationMs,
      ).clampTo(source.durationMs);
      final MixTrack? current = exists
          ? _project.tracks.firstWhere((MixTrack t) => t.id == recordTrackId)
          : null;
      if (current != null && clipCount >= MixProject.maxClips) {
        return '片段数量已达上限 ${MixProject.maxClips}';
      }
      final MixTrack track = current == null
          ? MixTrack(id: recordTrackId, source: source, clips: <MixClip>[clip])
          : current.copyWith(
              clips: List<MixClip>.unmodifiable(<MixClip>[...current.clips, clip]),
            );
      if (current == null) {
        await _loadPeaks(track);
      }
      await _loadClipPeaks(clip);
      final List<MixTrack> next = <MixTrack>[
        for (final MixTrack item in _project.tracks)
          if (item.id != recordTrackId) item,
        track,
      ];
      _mutate(List<MixTrack>.unmodifiable(next));
      _selectedTrackId = track.id;
      _selectedClipId = clip.id;
      _message = '已从试听条 ${_timecode(at)} 追加到录音轨';
      return null;
    } on PlatformException catch (error) {
      return error.code.startsWith('E_')
          ? engineErrorMessage(error.code)
          : '录音加入失败';
    } on Object catch (error) {
      return '录音加入失败：$error';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 兼容旧版的轨级/首片段参数编辑。
  void updateTrack(
    String id, {
    int? offsetMs,
    double? gainDb,
    bool? muted,
    TrimRange? trim,
    int? fadeInMs,
    int? fadeOutMs,
  }) {
    _mutate(
      List<MixTrack>.unmodifiable(
        _project.tracks.map((MixTrack t) {
          if (t.id != id) return t;
          return t.copyWith(
            offsetMs: offsetMs,
            gainDb: gainDb,
            muted: muted,
            trim: trim,
            fadeInMs: fadeInMs,
            fadeOutMs: fadeOutMs,
          );
        }).toList(),
      ),
    );
  }

  void selectClip(String trackId, String clipId) {
    if (_selectedTrackId == trackId && _selectedClipId == clipId) return;
    _selectedTrackId = trackId;
    _selectedClipId = clipId;
    notifyListeners();
  }

  void updateClip(
    String trackId,
    String clipId, {
    int? offsetMs,
    int? sourceStartMs,
    int? sourceEndMs,
    double? gainDb,
    bool? muted,
    int? fadeInMs,
    int? fadeOutMs,
  }) {
    _mutate(
      List<MixTrack>.unmodifiable(
        _project.tracks.map((MixTrack t) {
          if (t.id != trackId) return t;
          final List<MixClip> clips =
              t.clips.map((MixClip c) {
                if (c.id != clipId) return c;
                return c
                    .copyWith(
                      offsetMs: offsetMs,
                      sourceStartMs: sourceStartMs,
                      sourceEndMs: sourceEndMs,
                      gainDb: gainDb,
                      muted: muted,
                      fadeInMs: fadeInMs,
                      fadeOutMs: fadeOutMs,
                    )
                    .clampTo(t.mediaBound(c));
              }).toList()..sort(
                (MixClip a, MixClip b) => a.offsetMs.compareTo(b.offsetMs),
              );
          return t.copyWith(clips: List<MixClip>.unmodifiable(clips));
        }).toList(),
      ),
    );
  }

  void removeClip(String trackId, String clipId) {
    _mutate(
      List<MixTrack>.unmodifiable(
        _project.tracks.map((MixTrack t) {
          if (t.id != trackId) return t;
          return t.copyWith(
            clips: List<MixClip>.unmodifiable(
              t.clips.where((MixClip c) => c.id != clipId).toList(),
            ),
          );
        }).toList(),
      ),
    );
    if (_selectedClipId == clipId) _selectedClipId = '';
  }

  void removeTrack(String id) {
    final bool clearingLast = _project.tracks.length <= 1;
    _peaks.remove(id);
    _mutate(
      List<MixTrack>.unmodifiable(
        _project.tracks.where((MixTrack t) => t.id != id).toList(),
      ),
    );
    if (_selectedTrackId == id) _selectedTrackId = '';
    if (clearingLast || tracks.isEmpty) {
      _resetView();
      notifyListeners();
    }
  }

  /// 音轨被清空后回到默认视窗，避免下一次添加沿用旧时长的缩放和选区。
  void _resetView() {
    _playheadMs = 0;
    _selectionFollowsContent = true;
    _selection = const TrimRange(startMs: 0, endMs: 0);
    _zoom = 1;
    _viewportMs = 12000;
    _viewportAnchorMs = 0;
    _focusMs = 0;
    _focusSeq++;
    _selectedClipId = '';
    _selectedTrackId = '';
  }

  /// 把整段合成时间轴收进当前视窗。viewportMs * zoom 约等于「缩放为 1 时的可见毫秒」。
  void _fitToContent() {
    final double total = math.max(outputDurationMs + 4000, 12000).toDouble();
    _zoom = (_viewportMs * _zoom / total).clamp(0.02, 16).toDouble();
    _viewportAnchorMs = 0;
    _focusMs = 0;
    _focusSeq++;
  }

  /// 在播放头（或选区起点）分割：命中片段切成左右两段，源内区间同步拆分。
  int splitAt(int timelineMs, {bool allTracks = false}) {
    final int at = timelineMs.clamp(0, outputDurationMs).toInt();
    int count = 0;
    final List<MixTrack> next = <MixTrack>[];
    for (final MixTrack track in _project.tracks) {
      if (!allTracks && track.id != (selectedTrack?.id ?? '')) {
        next.add(track);
        continue;
      }
      final List<MixClip> clips = <MixClip>[];
      for (final MixClip clip in track.clips) {
        if (at <= clip.offsetMs + MixClip.minLengthMs ||
            at >= clip.endMs - MixClip.minLengthMs) {
          clips.add(clip);
          continue;
        }
        final int delta = at - clip.offsetMs;
        clips
          ..add(
            clip
                .copyWith(sourceEndMs: clip.sourceStartMs + delta, fadeOutMs: 0)
                .clampTo(track.mediaBound(clip)),
          )
          ..add(
            clip
                .branch(
                  id: _newClipId(),
                  sourceStartMs: clip.sourceStartMs + delta,
                  offsetMs: at,
                  fadeOutMs: clip.fadeOutMs,
                )
                .clampTo(track.mediaBound(clip)),
          );
        count++;
      }
      next.add(track.copyWith(clips: List<MixClip>.unmodifiable(clips)));
    }
    if (count > 0) _mutate(List<MixTrack>.unmodifiable(next));
    _message = count > 0 ? '已在 ${_timecode(at)} 切开 $count 个片段' : '播放头不在可切开的片段内';
    return count;
  }

  /// 把当前音轨里与选区重叠的部分切成独立音频块，左右两边留在原位。
  int cutSelection() {
    final String? trackId = _explicitTrackId();
    if (trackId == null) {
      _message = '请先点选音轨';
      notifyListeners();
      return 0;
    }
    if (!hasSelection) {
      _message = '请先确定要切割的选区';
      notifyListeners();
      return 0;
    }
    final int a = _selection.startMs;
    final int b = _selection.endMs;
    final MixTrack track =
        _project.tracks.firstWhere((MixTrack t) => t.id == trackId);
    final List<MixClip> clips = <MixClip>[];
    int cutCount = 0;
    String middleId = '';
    for (final MixClip clip in track.clips) {
      final int overlapStart = a > clip.offsetMs ? a : clip.offsetMs;
      final int overlapEnd = b < clip.endMs ? b : clip.endMs;
      final int leftLen = overlapStart - clip.offsetMs;
      final int rightLen = clip.endMs - overlapEnd;
      if (overlapEnd - overlapStart < MixClip.minLengthMs ||
          (leftLen < MixClip.minLengthMs && rightLen < MixClip.minLengthMs)) {
        clips.add(clip);
        continue;
      }
      final int taken = leftLen >= MixClip.minLengthMs ? leftLen : 0;
      if (leftLen >= MixClip.minLengthMs) {
        clips.add(
          clip
              .copyWith(sourceEndMs: clip.sourceStartMs + leftLen, fadeOutMs: 0)
              .clampTo(track.mediaBound(clip)),
        );
      }
      final MixClip middle = clip
          .branch(
            id: _newClipId(),
            sourceStartMs: clip.sourceStartMs + taken,
            sourceEndMs: clip.sourceStartMs + taken + (overlapEnd - overlapStart),
            offsetMs: overlapStart,
            fadeInMs: leftLen >= MixClip.minLengthMs ? 0 : clip.fadeInMs,
            fadeOutMs: rightLen >= MixClip.minLengthMs ? 0 : clip.fadeOutMs,
          )
          .clampTo(track.mediaBound(clip));
      clips.add(middle);
      if (middleId.isEmpty) middleId = middle.id;
      if (rightLen >= MixClip.minLengthMs) {
        clips.add(
          clip
              .branch(
                id: _newClipId(),
                sourceStartMs: clip.sourceEndMs - rightLen,
                offsetMs: overlapEnd,
                fadeOutMs: clip.fadeOutMs,
              )
              .clampTo(track.mediaBound(clip)),
        );
      }
      cutCount++;
    }
    if (cutCount == 0) {
      _message = '选区和音频块一样大，请先缩小选区再切割';
      notifyListeners();
      return 0;
    }
    clips.sort((MixClip x, MixClip y) => x.offsetMs.compareTo(y.offsetMs));
    _selectionFollowsContent = false;
    _message = '已把选区切成 $cutCount 个独立音频块';
    _mutate(
      List<MixTrack>.unmodifiable(
        _project.tracks
            .map(
              (MixTrack t) => t.id == trackId
                  ? t.copyWith(clips: List<MixClip>.unmodifiable(clips))
                  : t,
            )
            .toList(),
      ),
    );
    _selectedTrackId = trackId;
    _selectedClipId = middleId;
    final MixClip? middle = selectedClip;
    if (middle != null) {
      _selection = TrimRange(startMs: middle.offsetMs, endMs: middle.endMs);
    }
    notifyListeners();
    return cutCount;
  }

  /// 删除、静音、增益、淡入淡出只改当前点选的那一个音频块。
  int _editClips(
    _SelectionEdit mode, {
    double gainDb = 0,
    int fadeMs = 0,
  }) {
    final String? trackId = _explicitTrackId();
    final MixClip? target = selectedClip;
    if (trackId == null || target == null) {
      _message = '请先点选音频块';
      notifyListeners();
      return 0;
    }
    final MixTrack track =
        _project.tracks.firstWhere((MixTrack t) => t.id == trackId);
    if (!track.clips.any((MixClip clip) => clip.id == target.id)) {
      _message = '请先点选音频块';
      notifyListeners();
      return 0;
    }
    final List<MixClip> next = <MixClip>[];
    for (final MixClip clip in track.clips) {
      if (clip.id != target.id) {
        next.add(clip);
        continue;
      }
      if (mode == _SelectionEdit.delete) continue;
      final MixClip edited = switch (mode) {
        _SelectionEdit.mute => clip.copyWith(muted: true),
        _SelectionEdit.gain => clip.copyWith(
            gainDb: (clip.gainDb + gainDb).clamp(-60, 24).toDouble(),
          ),
        _SelectionEdit.fadeIn =>
          clip.copyWith(fadeInMs: fadeMs.clamp(0, clip.lengthMs)),
        _SelectionEdit.fadeOut =>
          clip.copyWith(fadeOutMs: fadeMs.clamp(0, clip.lengthMs)),
        _SelectionEdit.delete => clip,
      };
      next.add(edited.clampTo(track.mediaBound(clip)));
    }
    _message = switch (mode) {
      _SelectionEdit.delete => '已删除音频块',
      _SelectionEdit.mute => '已静音音频块',
      _SelectionEdit.gain => '已调整音频块音量',
      _SelectionEdit.fadeIn => '已为音频块设置淡入',
      _SelectionEdit.fadeOut => '已为音频块设置淡出',
    };
    _mutate(
      List<MixTrack>.unmodifiable(
        _project.tracks
            .map(
              (MixTrack t) =>
                  t.id == trackId ? t.copyWith(clips: List<MixClip>.unmodifiable(next)) : t,
            )
            .toList(),
      ),
    );
    return 1;
  }

  int deleteSelection() => _editClips(_SelectionEdit.delete);

  /// 用户点选过的音轨。不回落到第一条，避免误删未选中的音轨。
  String? _explicitTrackId() {
    if (_selectedTrackId.isNotEmpty &&
        _project.tracks.any((MixTrack t) => t.id == _selectedTrackId)) {
      return _selectedTrackId;
    }
    for (final MixTrack track in _project.tracks) {
      for (final MixClip clip in track.clips) {
        if (clip.id == _selectedClipId) return track.id;
      }
    }
    return null;
  }
  int muteSelection() => _editClips(_SelectionEdit.mute);
  int gainSelection(double db) => _editClips(_SelectionEdit.gain, gainDb: db);
  int fadeSelectionIn(int ms) => _editClips(_SelectionEdit.fadeIn, fadeMs: ms);
  int fadeSelectionOut(int ms) =>
      _editClips(_SelectionEdit.fadeOut, fadeMs: ms);

  /// 复制选中片段；若存在时间选区，则只复制选区与片段的交集。
  int copySelection() {
    _clipboard.clear();
    final int a = hasSelection ? _selection.startMs : -1;
    final int b = hasSelection ? _selection.endMs : -1;
    if (a >= 0) {
      for (final MixTrack track in _project.tracks) {
        for (final MixClip clip in track.clips) {
          final int start = a > clip.offsetMs ? a : clip.offsetMs;
          final int end = b < clip.endMs ? b : clip.endMs;
          if (end - start < MixClip.minLengthMs) continue;
          final int delta = start - clip.offsetMs;
          _clipboard.add(
            _CopiedClip(
              trackId: track.id,
              baseMs: start,
              clip: MixClip(
                id: clip.id,
                sourceStartMs: clip.sourceStartMs + delta,
                sourceEndMs: clip.sourceStartMs + delta + (end - start),
                offsetMs: 0,
                gainDb: clip.gainDb,
                muted: clip.muted,
              ),
            ),
          );
        }
      }
    } else {
      final MixClip? selected = selectedClip;
      final MixTrack? track = selectedTrack;
      if (selected != null && track != null) {
        _clipboard.add(
          _CopiedClip(
            trackId: track.id,
            baseMs: selected.offsetMs,
            clip: selected,
          ),
        );
      }
    }
    final int count = _clipboard.length;
    _message = count > 0 ? '已复制 $count 个片段，可粘贴到播放头位置' : '没有可复制的片段';
    notifyListeners();
    return count;
  }

  /// 粘贴到播放头（或指定时间轴位置），落在当前选中轨上。
  int pasteAt(int timelineMs) {
    final MixTrack? target = selectedTrack;
    if (target == null || _clipboard.isEmpty) return 0;
    if (clipCount + _clipboard.length > MixProject.maxClips) {
      _message = '片段数量已达上限 ${MixProject.maxClips}';
      notifyListeners();
      return 0;
    }
    final int base = _clipboard
        .map((_CopiedClip c) => c.baseMs)
        .reduce((int x, int y) => x < y ? x : y);
    final int at = snapMs(timelineMs).clamp(0, 1 << 31);
    final List<MixClip> added = <MixClip>[];
    for (final _CopiedClip item in _clipboard) {
      added.add(
        item.clip
            .branch(
              id: _newClipId(),
              offsetMs: at + (item.baseMs - base),
            )
            .clampTo(target.mediaBound(item.clip)),
      );
    }
    final List<MixClip> clips = <MixClip>[...target.clips, ...added]
      ..sort((MixClip a, MixClip b) => a.offsetMs.compareTo(b.offsetMs));
    _mutate(
      List<MixTrack>.unmodifiable(
        _project.tracks
            .map(
              (MixTrack t) => t.id == target.id
                  ? t.copyWith(clips: List<MixClip>.unmodifiable(clips))
                  : t,
            )
            .toList(),
      ),
    );
    _selectedTrackId = target.id;
    _selectedClipId = added.first.id;
    _message = '已粘贴 ${added.length} 个片段到 ${_timecode(at)}';
    notifyListeners();
    return added.length;
  }

  /// 复制当前点选的音频块，紧接在它后面。
  void duplicateClip() {
    final String? trackId = _explicitTrackId();
    final MixClip? selected = selectedClip;
    if (trackId == null || selected == null) return;
    final MixTrack track =
        _project.tracks.firstWhere((MixTrack t) => t.id == trackId);
    if (!track.clips.any((MixClip clip) => clip.id == selected.id)) return;
    if (clipCount >= MixProject.maxClips) {
      _message = '片段数量已达上限 ${MixProject.maxClips}';
      notifyListeners();
      return;
    }
    final MixClip copy = selected
        .branch(
          id: _newClipId(),
          offsetMs: selected.endMs,
          fadeInMs: selected.fadeInMs,
          fadeOutMs: selected.fadeOutMs,
        )
        .clampTo(track.mediaBound(selected));
    final List<MixClip> clips = <MixClip>[...track.clips, copy]
      ..sort((MixClip a, MixClip b) => a.offsetMs.compareTo(b.offsetMs));
    _message = '已复制音频块到 ${_timecode(copy.offsetMs)}';
    _mutate(
      List<MixTrack>.unmodifiable(
        _project.tracks
            .map(
              (MixTrack t) => t.id == track.id
                  ? t.copyWith(clips: List<MixClip>.unmodifiable(clips))
                  : t,
            )
            .toList(),
      ),
    );
    _selectedClipId = copy.id;
    notifyListeners();
  }

  // ---------- 撤销重做 / 草稿 ----------

  void _pushUndo() {
    _undoStack.add(_project);
    if (_undoStack.length > 60) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_project);
    _project = _undoStack.removeLast();
    _previewPath = '';
    _syncContentSelection();
    _message = '已撤销';
    notifyListeners();
    _scheduleSave();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_project);
    _project = _redoStack.removeLast();
    _previewPath = '';
    _syncContentSelection();
    _message = '已重做';
    notifyListeners();
    _scheduleSave();
  }

  void _mutate(List<MixTrack> tracks) {
    if (!_gestureActive) _pushUndo();
    // 片段已改变，旧试听文件不再对应当前工程，下次试听重新渲染。
    _previewPath = '';
    _project = _project.copyWith(
      tracks: tracks,
      dirty: true,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    // 切分/删除后原片段 id 可能已不存在，清掉失效选中态避免属性面板指向幽灵片段。
    if (_selectedClipId.isNotEmpty && selectedClip == null) {
      _selectedClipId = '';
    }
    _syncContentSelection();
    notifyListeners();
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), () async {
      await _drafts.save(_project.copyWith(dirty: false));
    });
  }

  Future<void> clearAll() async {
    _peaks.clear();
    _clipPeaks.clear();
    _clipboard.clear();
    _undoStack.clear();
    _redoStack.clear();
    _resetView();
    _mutate(const <MixTrack>[]);
    await _drafts.clear();
  }

  // ---------- 导出 / 试听 ----------

  /// 构造导出规格；多轨合成固定「另存为新文件」，不覆盖任何源文件。
  ExportSpec buildSpec({
    required ExportFormat format,
    required int bitrateKbps,
    required String fileName,
    int sampleRate = 0,
    String? targetUri,
  }) {
    return ExportSpec(
      projectId: _project.id,
      range: TrimRange(startMs: 0, endMs: outputDurationMs),
      format: format,
      bitrateKbps: bitrateKbps,
      strategy: WriteStrategy.saveAs,
      durationMs: outputDurationMs,
      fileName: fileName,
      targetUri: targetUri,
      sampleRate: sampleRate,
      tracks: _project.toExportTracks(),
    );
  }

  /// 试听：先在本地渲染一遍混音，再交给原生播放器播放同一份结果。
  /// 默认从试听条（播放头）开始；[fromSelection] 时从选区起点听到选区终点。
  Future<void> togglePreview({bool fromSelection = false}) async {
    if (_previewing && !fromSelection) {
      await engine.pause();
      _previewing = false;
      notifyListeners();
      return;
    }
    if (!canExport) {
      _message = '请先添加至少一条音轨';
      notifyListeners();
      return;
    }
    final bool useSelection = fromSelection && hasSelection;
    final int start = useSelection ? _selection.startMs : _playheadMs;
    final int end = useSelection ? _selection.endMs : outputDurationMs;
    _busy = true;
    _message = '正在生成混音试听…';
    notifyListeners();
    try {
      final String path = _previewPath.isNotEmpty
          ? _previewPath
          : await engine.mixPreview(
              buildSpec(
                format: ExportFormat.aac,
                bitrateKbps: 128,
                fileName: 'preview.m4a',
              ),
            );
      if (path.isEmpty) {
        _message = '试听渲染失败，请检查音轨设置';
      } else {
        _previewPath = path;
        final int safeStart =
            start.clamp(0, math.max(0, outputDurationMs - 100)).toInt();
        await engine.play(
            uri: path, startMs: safeStart, endMs: math.max(end, safeStart + 100));
        _playheadMs = safeStart;
        _previewing = true;
        _message = useSelection
            ? '正在试听选区 ${_timecode(safeStart)} → ${_timecode(end)}'
            : '从 ${_timecode(safeStart)} 开始试听混音结果';
      }
    } on PlatformException catch (error) {
      _message = error.code.startsWith('E_')
          ? engineErrorMessage(error.code)
          : '试听失败';
    } on Object {
      _message = '试听失败，请重试';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 「试听选区」：从选区起点开始，忽略试听条当前位置（PRD §17.4）。
  Future<void> previewSelection() async {
    if (!hasSelection) {
      _message = '请先在时间轴上框出选区';
      notifyListeners();
      return;
    }
    await togglePreview(fromSelection: true);
  }

  Future<void> export(ExportSpec spec) async {
    _exportState = ExportState.running;
    _exportProgress = 0;
    _exportMessage = '';
    _exportErrorCode = '';
    notifyListeners();
    try {
      final String uri = await engine.export(spec);
      if (_exportState == ExportState.cancelled) return;
      _exportState = uri.isEmpty ? ExportState.failure : ExportState.success;
      _exportMessage = uri.isEmpty ? '合成失败，请重试或更换格式' : uri;
    } on Object catch (error) {
      _exportState = ExportState.failure;
      if (error is PlatformException && error.code.startsWith('E_')) {
        _exportErrorCode = error.code;
      }
      _exportMessage = error.toString();
    }
    notifyListeners();
  }

  void cancelExport() {
    if (_exportState != ExportState.running) return;
    _exportState = ExportState.cancelled;
    unawaited(engine.cancel('mix-task'));
    notifyListeners();
  }

  void resetExportState() {
    _exportState = ExportState.idle;
    _exportProgress = 0;
    _exportMessage = '';
    notifyListeners();
  }

  void clearMessage() {
    if (message.isEmpty && _lastAction == null) return;
    _message = '';
    notifyListeners();
  }

  /// 把任意动作登记成可见反馈；UI 也可直接调用（例如清除选区、对话框取消）。
  void noteAction(
    ActionKind kind,
    String text, {
    String detail = '',
    bool undoable = false,
  }) {
    _message = text;
    if (text.isEmpty) return;
    final ActionRecord record = ActionRecord(
      kind: kind,
      title: text,
      detail: detail,
      startMs: hasSelection ? _selection.startMs : null,
      endMs: hasSelection ? _selection.endMs : null,
      undoable: undoable && canUndo,
    );
    _lastAction = record;
    _actionHistory.add(record);
    if (_actionHistory.length > 40) _actionHistory.removeAt(0);
  }

  /// 私有 setter：所有既有 `_message = '…'` 赋值自动转成结构化操作反馈，
  /// 同时保留 [message] 的旧文案契约供测试与旧界面使用。
  set _message(String text) {
    _messageText = text;
    if (text.isEmpty) {
      _lastAction = null;
      return;
    }
    final ActionKind kind = _kindOf(text);
    final ActionRecord record = ActionRecord(
      kind: kind,
      title: text,
      detail: hasSelection
          ? '${_timecode(_selection.startMs)} → ${_timecode(_selection.endMs)}'
          : '',
      startMs: hasSelection ? _selection.startMs : null,
      endMs: hasSelection ? _selection.endMs : null,
      undoable: kind.reversible && canUndo,
    );
    _lastAction = record;
    _actionHistory.add(record);
    if (_actionHistory.length > 40) _actionHistory.removeAt(0);
  }

  ActionKind _kindOf(String text) {
    if (text.startsWith('已删除')) return ActionKind.delete;
    if (text.startsWith('已静音')) return ActionKind.mute;
    if (text.startsWith('已撤销')) return ActionKind.undo;
    if (text.startsWith('已重做')) return ActionKind.redo;
    if (text.startsWith('已切开') || text.startsWith('已把选区切成')) {
      return ActionKind.split;
    }
    if (text.startsWith('已复制片段') || text.startsWith('已复制音频块')) {
      return ActionKind.duplicate;
    }
    if (text.startsWith('已复制')) return ActionKind.copy;
    if (text.startsWith('已粘贴')) return ActionKind.paste;
    if (text.startsWith('已清除') || text.startsWith('已取消')) {
      return ActionKind.clearSelection;
    }
    if (text.contains('淡入')) return ActionKind.fadeIn;
    if (text.contains('淡出')) return ActionKind.fadeOut;
    if (text.contains('音量')) return ActionKind.gain;
    if (text.contains('定位') || text.contains('缩放') || text.contains('适应')) {
      return ActionKind.zoom;
    }
    return ActionKind.info;
  }

  void _onEngineEvent(AudioEngineEvent event) {
    switch (event.type) {
      case AudioEngineEventType.exportProgress:
        _exportProgress = event.progress.clamp(0, 1).toDouble();
      case AudioEngineEventType.playhead:
        _playheadMs = event.playheadMs.clamp(0, outputDurationMs).toInt();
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
    unawaited(engine.pause());
    super.dispose();
  }

  String _newClipId() =>
      'c_${DateTime.now().microsecondsSinceEpoch}_${_clipSeq++}';
  int _clipSeq = 0;

  String _timecode(int ms) {
    final int totalSeconds = ms ~/ 1000;
    final int millis = ms % 1000;
    return '${(totalSeconds ~/ 60).toString().padLeft(2, '0')}:'
        '${(totalSeconds % 60).toString().padLeft(2, '0')}.'
        '${millis.toString().padLeft(3, '0')}';
  }
}

enum _SelectionEdit { delete, mute, gain, fadeIn, fadeOut }

class _CopiedClip {
  const _CopiedClip({
    required this.trackId,
    required this.baseMs,
    required this.clip,
  });

  final String trackId;
  final int baseMs;
  final MixClip clip;
}
