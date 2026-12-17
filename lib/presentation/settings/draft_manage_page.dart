import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/project_controller.dart';
import '../../domain/audio_project.dart';
import '../../domain/audio_source.dart';
import '../../utils/time_format.dart';
import '../mix/mix_page.dart';

/// 最近工程管理（PRD §5.2.3）：列出草稿、恢复编辑、删除、清空。
class DraftManagePage extends StatefulWidget {
  const DraftManagePage({super.key, required this.controller});

  final ProjectController controller;

  @override
  State<DraftManagePage> createState() => _DraftManagePageState();
}

class _DraftManagePageState extends State<DraftManagePage> {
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

  Future<void> _delete(AudioProject project) async {
    await widget.controller.deleteDraft(project.id);
    await _load();
    if (mounted) _hint('已删除「${project.source.displayName}」的草稿');
  }

  Future<void> _clearAll() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('清空全部草稿？'),
        content: const Text('只删除工程记录（选区与编辑历史），不会删除任何音频文件。'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    for (final AudioProject project in _items) {
      await widget.controller.deleteDraft(project.id);
    }
    await _load();
    if (mounted) _hint('已清空全部草稿');
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('最近工程'),
        actions: <Widget>[
          if (_items.isNotEmpty)
            TextButton(onPressed: () => unawaited(_clearAll()), child: const Text('清空')),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.folder_open_outlined, size: 40, color: scheme.primary),
                      const SizedBox(height: 10),
                      const Text('暂无草稿'),
                      const SizedBox(height: 4),
                      Text('导入音频后会自动保存草稿',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: _items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (BuildContext ctx, int i) => _DraftTile(
                    project: _items[i],
                    onResume: () => unawaited(_resume(_items[i])),
                    onDelete: () => unawaited(_delete(_items[i])),
                  ),
                ),
    );
  }

  void _hint(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _DraftTile extends StatelessWidget {
  const _DraftTile({required this.project, required this.onResume, required this.onDelete});

  final AudioProject project;
  final VoidCallback onResume;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: scheme.secondaryContainer,
          child: Icon(Icons.waves_rounded, color: scheme.onSecondaryContainer),
        ),
        title: Text(project.source.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          '${project.source.codec.label} · ${formatTimecode(project.source.durationMs)} · '
          '选区 ${formatTimecode(project.range.startMs)}–${formatTimecode(project.range.endMs)} · '
          '${project.commands.length} 步编辑${project.backupUri != null ? ' · 有备份' : ''}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        isThreeLine: true,
        trailing: IconButton(
          tooltip: '删除草稿',
          icon: const Icon(Icons.delete_outline_rounded),
          onPressed: onDelete,
        ),
        onTap: onResume,
      ),
    );
  }
}
