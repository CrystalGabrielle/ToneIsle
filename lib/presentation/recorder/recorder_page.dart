import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/project_controller.dart';
import '../../infrastructure/audio_engine_channel.dart';
import '../../infrastructure/recorder_service.dart';
import '../../utils/time_format.dart';
import '../mix/mix_page.dart';

enum _Phase { idle, recording, paused }

/// 内置录音页（PRD F-14）：录制 → 试听 → 直接进剪辑 / 另存到设备。
/// 录音产物存于应用私有目录，卸载应用会一并删除，故提供「保存到设备」。
class RecorderPage extends StatefulWidget {
  const RecorderPage({
    super.key,
    required this.controller,
    this.recorder = const RecorderService(),
    this.engine,
  });

  final ProjectController controller;
  final RecorderService recorder;
  final AudioEngine? engine;

  @override
  State<RecorderPage> createState() => _RecorderPageState();
}

class _RecorderPageState extends State<RecorderPage> {
  late final AudioEngine _engine;
  final List<RecordingFile> _items = <RecordingFile>[];
  Timer? _previewTimer;
  _Phase _phase = _Phase.idle;
  String _playingPath = '';

  RecorderService get _recorder => widget.recorder;

  @override
  void initState() {
    super.initState();
    _engine = widget.engine ?? NativeAudioEngine();
    unawaited(_refresh());
    unawaited(_restoreState());
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    super.dispose();
  }

  /// 页面被重建（如旋转）时恢复正在进行的录音状态，避免「在录但界面显示未录」。
  Future<void> _restoreState() async {
    try {
      final bool running = await _recorder.isRecording();
      if (!running || !mounted) return;
      setState(() => _phase = _Phase.recording);
    } on Object {
      // 无平台插件时不阻塞页面。
    }
  }

  Future<void> _refresh() async {
    List<RecordingFile> items = <RecordingFile>[];
    try {
      items = await _recorder.list();
    } on Object {
      items = <RecordingFile>[];
    }
    if (!mounted) return;
    setState(() {
      _items
        ..clear()
        ..addAll(items);
    });
  }

  Future<void> _start() async {
    try {
      final RecordingFile? started = await _recorder.start();
      if (!mounted) return;
      if (started == null) {
        _hint('录音启动失败，请检查麦克风是否被其他应用占用');
        return;
      }
      setState(() => _phase = _Phase.recording);
    } on PlatformException catch (error) {
      if (!mounted) return;
      _hint(error.code == 'E_PERMISSION_DENIED'
          ? '需要麦克风权限才能录音，请在系统设置中允许后重试'
          : '录音启动失败：${error.message ?? error.code}');
    } on Object {
      if (mounted) _hint('录音启动失败，请重试');
    }
  }

  Future<void> _pause() async {
    final bool ok = await _recorder.pause();
    if (!mounted) return;
    if (ok) {
      setState(() => _phase = _Phase.paused);
    } else {
      _hint('当前设备不支持暂停，可直接停止');
    }
  }

  Future<void> _resume() async {
    final bool ok = await _recorder.resume();
    if (!mounted) return;
    if (ok) setState(() => _phase = _Phase.recording);
  }

  Future<void> _stop() async {
    final RecordingFile? saved = await _recorder.stop();
    if (!mounted) return;
    setState(() => _phase = _Phase.idle);
    await _refresh();
    if (!mounted) return;
    if (saved == null) {
      _hint('录音过短或保存失败，请重试');
      return;
    }
    await _openInMix(saved);
  }

  Future<void> _discard() async {
    await _recorder.discard();
    if (!mounted) return;
    setState(() => _phase = _Phase.idle);
    _hint('已放弃本次录音');
  }

  Future<void> _preview(RecordingFile item) async {
    if (_playingPath == item.path) {
      await _engine.pause();
      _previewTimer?.cancel();
      if (mounted) setState(() => _playingPath = '');
      return;
    }
    try {
      final source = await _engine.probe(item.path);
      _previewTimer?.cancel();
      await _engine.play(uri: item.path, startMs: 0, endMs: source.durationMs);
      if (!mounted) return;
      setState(() => _playingPath = item.path);
      _previewTimer = Timer(Duration(milliseconds: source.durationMs + 200), () {
        if (mounted) setState(() => _playingPath = '');
      });
    } on Object {
      if (mounted) _hint('试听失败，文件可能已损坏');
    }
  }

  Future<void> _openInMix(RecordingFile item) async {
    await _engine.pause();
    _previewTimer?.cancel();
    if (mounted) setState(() => _playingPath = '');
    try {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MixPage(
            controller: widget.controller,
            initialUri: item.path,
          ),
        ),
      );
    } on Object catch (error) {
      if (mounted) _hint('打开失败：$error');
    }
  }

  Future<void> _saveToDevice(RecordingFile item) async {
    try {
      final String? uri = await widget.controller.fileService.saveFile(
        path: item.path,
        fileName: item.name,
        mime: 'audio/mp4',
      );
      if (!mounted) return;
      if (uri == null || uri.isEmpty) {
        _hint('未保存或保存失败');
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('已保存到设备，可在系统文件管理器中找到'),
          action: SnackBarAction(
            label: '分享',
            onPressed: () => unawaited(
              widget.controller.fileService.share(uri: uri, mime: 'audio/mp4'),
            ),
          ),
        ),
      );
    } on Object {
      if (mounted) _hint('保存到设备失败，请重试');
    }
  }

  Future<void> _rename(RecordingFile item) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => _NameDialog(initial: item.name),
    );
    if (name == null || name.trim().isEmpty) return;
    final RecordingFile? renamed = await _recorder.rename(item.path, name);
    await _refresh();
    if (!mounted) return;
    _hint(renamed == null ? '重命名失败' : '已重命名为「${renamed.name}」');
  }

  Future<void> _delete(RecordingFile item) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('删除录音？'),
        content: Text('「${item.name}」将从应用内删除，此操作不可恢复。'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (_playingPath == item.path) {
      await _engine.pause();
      _previewTimer?.cancel();
      if (mounted) setState(() => _playingPath = '');
    }
    await _recorder.delete(item.path);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('录音')),
      body: Column(
        children: <Widget>[
          _RecordPanel(
            phase: _phase,
            recorder: _recorder,
            onStart: _start,
            onPause: _pause,
            onResume: _resume,
            onStop: _stop,
            onDiscard: _discard,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: <Widget>[
                Text('我的录音', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                Text('${_items.length} 个文件 · 仅存本机',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Expanded(
            child: _items.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.mic_none_rounded, size: 40, color: scheme.primary),
                        const SizedBox(height: 10),
                        const Text('还没有录音'),
                        const SizedBox(height: 4),
                        Text('点上方「开始录音」，录完直接进入多轨',
                            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: _items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (BuildContext ctx, int i) => _RecordingTile(
                      item: _items[i],
                      playing: _playingPath == _items[i].path,
                      onPreview: () => unawaited(_preview(_items[i])),
                      onEdit: () => unawaited(_openInMix(_items[i])),
                      onSave: () => unawaited(_saveToDevice(_items[i])),
                      onRename: () => unawaited(_rename(_items[i])),
                      onDelete: () => unawaited(_delete(_items[i])),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  void _hint(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _RecordPanel extends StatelessWidget {
  const _RecordPanel({
    required this.phase,
    required this.recorder,
    required this.onStart,
    required this.onPause,
    required this.onResume,
    required this.onStop,
    required this.onDiscard,
  });

  final _Phase phase;
  final RecorderService recorder;
  final VoidCallback? onStart;
  final Future<void> Function() onPause;
  final Future<void> Function() onResume;
  final Future<void> Function() onStop;
  final Future<void> Function() onDiscard;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool active = phase != _Phase.idle;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      color: scheme.primaryContainer.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  phase == _Phase.paused ? Icons.pause_circle_outline_rounded : Icons.mic_rounded,
                  size: 18,
                  color: active ? scheme.error : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  phase == _Phase.recording
                      ? '正在录音'
                      : phase == _Phase.paused
                          ? '已暂停'
                          : '准备就绪 · AAC / M4A 44.1 kHz',
                  style: theme.textTheme.labelLarge,
                ),
              ],
            ),
            // 计时与电平由独立组件驱动，且排除语义节点：避免 120ms 刷新
            // 造成无障碍事件风暴（真机 uiautomator 一直等不到 idle）。
            _LiveMeters(active: active, recorder: recorder, theme: theme, scheme: scheme),
            const SizedBox(height: 16),
            if (!active)
              FilledButton.icon(
                onPressed: onStart,
                icon: const Icon(Icons.fiber_manual_record_rounded),
                label: const Text('开始录音'),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14)),
              )
            else
              Wrap(
                spacing: 10,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  if (phase == _Phase.recording)
                    OutlinedButton.icon(
                      onPressed: () => unawaited(onPause()),
                      icon: const Icon(Icons.pause_rounded),
                      label: const Text('暂停'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: () => unawaited(onResume()),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('继续'),
                    ),
                  FilledButton.icon(
                    onPressed: () => unawaited(onStop()),
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('停止并保存'),
                  ),
                  TextButton(
                    onPressed: () => unawaited(onDiscard()),
                    child: const Text('放弃'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// 实时计时 + 电平：只重绘自身，且排除语义节点（无障碍不会被高频刷新淹没）。
class _LiveMeters extends StatefulWidget {
  const _LiveMeters({
    required this.active,
    required this.recorder,
    required this.theme,
    required this.scheme,
  });

  final bool active;
  final RecorderService recorder;
  final ThemeData theme;
  final ColorScheme scheme;

  @override
  State<_LiveMeters> createState() => _LiveMetersState();
}

class _LiveMetersState extends State<_LiveMeters> {
  Timer? _ticker;
  int _elapsedMs = 0;
  double _level = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant _LiveMeters old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) {
      if (widget.active) {
        _elapsedMs = 0;
        _level = 0;
        _start();
      } else {
        _ticker?.cancel();
        setState(() {
          _elapsedMs = 0;
          _level = 0;
        });
      }
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _start() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 120), (Timer _) async {
      if (!mounted) return;
      try {
        final int elapsed = await widget.recorder.elapsedMs();
        final double level = await widget.recorder.amplitude();
        if (!mounted) return;
        setState(() {
          _elapsedMs = elapsed;
          _level = level;
        });
      } on Object {
        // 单次采样失败不影响录音。
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Column(
        children: <Widget>[
          const SizedBox(height: 8),
          Text(
            formatTimecode(_elapsedMs),
            style: widget.theme.textTheme.displaySmall?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: widget.active ? _level.clamp(0.02, 1.0).toDouble() : 0,
              minHeight: 10,
              backgroundColor: widget.scheme.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 6),
          Text('实时音量',
              style: widget.theme.textTheme.bodySmall
                  ?.copyWith(color: widget.scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _RecordingTile extends StatelessWidget {
  const _RecordingTile({
    required this.item,
    required this.playing,
    required this.onPreview,
    required this.onEdit,
    required this.onSave,
    required this.onRename,
    required this.onDelete,
  });

  final RecordingFile item;
  final bool playing;
  final VoidCallback onPreview;
  final VoidCallback onEdit;
  final VoidCallback onSave;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final DateTime created = DateTime.fromMillisecondsSinceEpoch(item.createdAtMs);
    final String stamp = '${created.month.toString().padLeft(2, '0')}-${created.day.toString().padLeft(2, '0')} '
        '${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                CircleAvatar(
                  backgroundColor: scheme.secondaryContainer,
                  child: Icon(Icons.audiotrack_rounded, color: scheme.onSecondaryContainer, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                      Text('$stamp · ${formatFileSize(item.sizeBytes)}',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: playing ? '停止试听' : '试听',
                  icon: Icon(playing ? Icons.stop_circle_outlined : Icons.play_circle_outline_rounded),
                  onPressed: onPreview,
                ),
                PopupMenuButton<String>(
                  onSelected: (String value) {
                    switch (value) {
                      case 'save':
                        onSave();
                      case 'rename':
                        onRename();
                      case 'delete':
                        onDelete();
                    }
                  },
                  itemBuilder: (BuildContext ctx) => const <PopupMenuEntry<String>>[
                    PopupMenuItem<String>(value: 'save', child: Text('保存到设备')),
                    PopupMenuItem<String>(value: 'rename', child: Text('重命名')),
                    PopupMenuItem<String>(value: 'delete', child: Text('删除')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.content_cut_rounded, size: 16),
                label: const Text('用多轨剪辑'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial});

  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initial.endsWith('.m4a')
          ? widget.initial.substring(0, widget.initial.length - 4)
          : widget.initial,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: '名称', suffixText: '.m4a'),
        onSubmitted: (String value) => Navigator.of(context).pop(value),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('确定'),
        ),
      ],
    );
  }
}
