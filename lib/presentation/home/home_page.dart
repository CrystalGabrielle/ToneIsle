import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/project_controller.dart';
import '../../domain/audio_project.dart';
import '../../domain/audio_source.dart';
import '../../utils/time_format.dart';
import '../mix/mix_page.dart';
import '../settings/draft_manage_page.dart';
import '../settings/settings_page.dart';
import '../widgets/brand_logo.dart';

/// 首页：一个混音入口、最近工程、格式说明。录音在混音页里直接开一条新音轨。
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.controller});

  final ProjectController controller;

  void _openMix(BuildContext context) {
    unawaited(Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MixPage(controller: controller)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    const Color ink = Colors.white;
    final Color muted = Colors.white.withValues(alpha: 0.68);
    return Scaffold(
      backgroundColor: BrandColors.deep,
      body: Stack(
        children: <Widget>[
          const Positioned.fill(child: CustomPaint(painter: _HomeBackdropPainter())),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const BrandLogo(size: 42),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '音屿',
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'ToneIsle · 本地混音',
                            style: theme.textTheme.labelMedium?.copyWith(color: BrandColors.cyan),
                          ),
                          Text(
                            '本应用由 AI 生成',
                            style: theme.textTheme.labelSmall?.copyWith(color: muted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '设置',
                      color: ink,
                      icon: const Icon(Icons.tune_rounded),
                      onPressed: () => unawaited(Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SettingsPage(controller: controller),
                        ),
                      )),
                    ),
                  ],
                ),
                const SizedBox(height: 56),
                Text(
                  '把声音，混成你想要的样子',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '导入已有音频，或在混音里直接录一条新音轨。',
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted, height: 1.4),
                ),
                const SizedBox(height: 28),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: BrandColors.cyan,
                      foregroundColor: BrandColors.deep,
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                      textStyle: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    onPressed: () => _openMix(context),
                    icon: const Icon(Icons.graphic_eq_rounded),
                    label: const Text('开始混音'),
                  ),
                ),
                const SizedBox(height: 56),
                Row(
                  children: <Widget>[
                    Text(
                      '最近工程',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => unawaited(Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => DraftManagePage(controller: controller),
                        ),
                      )),
                      child: const Text('管理', style: TextStyle(color: BrandColors.cyan)),
                    ),
                  ],
                ),
                _RecentDrafts(controller: controller),
                const SizedBox(height: 28),
                Text(
                  '导入 MP3 · AAC/M4A · WAV · FLAC · OGG',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
                const SizedBox(height: 4),
                Text(
                  '导出 MP3 · AAC/M4A · WAV',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
                const SizedBox(height: 16),
                Text(
                  '全部音频在设备本地处理，不上传、不联网。',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 整页深空背景：渐变、两团光晕和一条低对比声波。
class _HomeBackdropPainter extends CustomPainter {
  const _HomeBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final Rect full = Offset.zero & size;
    canvas.drawRect(
      full,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF12275F), BrandColors.deep],
        ).createShader(full),
    );
    void glow(Offset center, double radius, Color color) {
      final Rect rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: <Color>[color, Colors.transparent],
          ).createShader(rect),
      );
    }

    glow(Offset(size.width * 0.85, size.height * 0.08), size.width * 0.55, BrandColors.cyan.withValues(alpha: 0.22));
    glow(Offset(size.width * 0.1, size.height * 0.42), size.width * 0.48, BrandColors.indigo.withValues(alpha: 0.28));

    final Paint wave = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final Path path = Path();
    const double amp = 18;
    final double y = size.height * 0.34;
    path.moveTo(0, y);
    for (double x = 0; x <= size.width; x += 8) {
      path.lineTo(x, y + amp * math.sin(x / 42));
    }
    canvas.drawPath(path, wave);
  }

  @override
  bool shouldRepaint(covariant _HomeBackdropPainter old) => false;
}

/// 最近工程：从私有目录 JSON 草稿恢复（PRD §5.2.3）。
class _RecentDrafts extends StatefulWidget {
  const _RecentDrafts({required this.controller});

  final ProjectController controller;

  @override
  State<_RecentDrafts> createState() => _RecentDraftsState();
}

class _RecentDraftsState extends State<_RecentDrafts> {
  List<AudioProject> _items = <AudioProject>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<AudioProject> items = <AudioProject>[];
    try {
      items = await widget.controller.recentDrafts();
    } on Object {
      // 无平台插件（测试环境）或草稿目录不可读时降级为空状态，不阻塞首页。
      items = <AudioProject>[];
    }
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  Future<void> _resume(AudioProject project) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MixPage(
          controller: widget.controller,
          initialUri: project.source.uri,
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    const Color ink = Colors.white;
    final Color muted = Colors.white.withValues(alpha: 0.62);
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: BrandColors.cyan),
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          '还没有工程。开始混音后，可以随时回来继续。',
          style: theme.textTheme.bodyMedium?.copyWith(color: muted),
        ),
      );
    }
    return Column(
      children: _items
          .map((AudioProject p) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.graphic_eq_rounded, color: BrandColors.cyan),
                title: Text(
                  p.source.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(color: ink),
                ),
                subtitle: Text(
                  '${p.source.codec.label} · ${formatTimecode(p.source.durationMs)} · ${_stamp(p.updatedAtMs)}'
                  '${p.backupUri != null ? ' · 有备份' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
                trailing: IconButton(
                  tooltip: '删除草稿',
                  color: muted,
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () async {
                    await widget.controller.deleteDraft(p.id);
                    await _load();
                  },
                ),
                onTap: () => unawaited(_resume(p)),
              ))
          .toList(),
    );
  }

  String _stamp(int ms) {
    if (ms <= 0) return '草稿';
    final DateTime d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}
