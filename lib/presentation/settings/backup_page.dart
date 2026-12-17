import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/project_controller.dart';
import '../../infrastructure/file_service.dart';
import '../../utils/time_format.dart';

/// 覆盖备份管理（PRD §5.2.2 规则 5）：列出备份、一键恢复、删除。
class BackupPage extends StatefulWidget {
  const BackupPage({super.key, required this.controller});

  final ProjectController controller;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  List<BackupRecord> _items = <BackupRecord>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<BackupRecord> items = <BackupRecord>[];
    try {
      items = await widget.controller.fileService.listBackups();
    } on Object {
      items = <BackupRecord>[];
    }
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('覆盖备份')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: <Widget>[
                  Icon(Icons.shield_outlined, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('每次覆盖源文件前都会自动备份。恢复会把原始内容写回原位置，不影响当前工程草稿。',
                        style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (_items.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: <Widget>[
                    Icon(Icons.backup_outlined, size: 34, color: scheme.primary),
                    const SizedBox(height: 10),
                    Text('暂无备份', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text('使用「覆盖源文件」导出后会自动生成备份',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        textAlign: TextAlign.center),
                  ],
                ),
              ),
            )
          else
            ..._items.map((BackupRecord record) => Card(
                  child: ListTile(
                    leading: Icon(Icons.history_rounded, color: scheme.primary),
                    title: Text(record.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${formatFileSize(record.sizeBytes)} · ${_stamp(record.createdAtMs)}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        TextButton(
                          onPressed: () => unawaited(_restore(record)),
                          child: const Text('恢复'),
                        ),
                        IconButton(
                          tooltip: '删除备份',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () async {
                            await widget.controller.fileService.deleteBackup(record.path);
                            await _load();
                          },
                        ),
                      ],
                    ),
                  ),
                )),
        ],
      ),
    );
  }

  Future<void> _restore(BackupRecord record) async {
    final bool ok = await widget.controller.fileService.restoreBackup(record.projectId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? '已恢复原始文件' : '恢复失败，原文件权限可能已失效')),
    );
  }

  String _stamp(int ms) {
    if (ms <= 0) return '备份';
    final DateTime d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}
