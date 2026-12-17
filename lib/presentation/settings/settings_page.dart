import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/project_controller.dart';
import '../../domain/app_settings.dart';
import '../../domain/export_spec.dart';
import '../../infrastructure/crash_logger.dart';
import '../widgets/brand_logo.dart';
import 'backup_page.dart';
import 'draft_manage_page.dart';

/// 设置页：所有选项即时生效并持久化到应用私有目录（PRD §6.3）。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  final ProjectController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: AnimatedBuilder(
            animation: controller,
            builder: (BuildContext context, Widget? _) => _body(context),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final AppSettings settings = controller.settings;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const _SectionTitle('导出默认值'),
        Card(
          child: Column(
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.audio_file_outlined),
                title: const Text('默认格式'),
                subtitle: const Text('打开导出面板时的初始格式'),
                trailing: DropdownButton<ExportFormat>(
                  value: settings.defaultFormat,
                  underline: const SizedBox.shrink(),
                  items: ExportFormat.values
                      .map((ExportFormat f) => DropdownMenuItem<ExportFormat>(value: f, child: Text(f.label)))
                      .toList(),
                  onChanged: (ExportFormat? v) => unawaited(
                    controller.updateSettings(settings.copyWith(defaultFormat: v ?? ExportFormat.mp3)),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.speed_outlined),
                title: const Text('默认码率'),
                subtitle: const Text('MP3 / AAC 有效，WAV 为无损'),
                trailing: DropdownButton<int>(
                  value: settings.defaultBitrate,
                  underline: const SizedBox.shrink(),
                  items: const <int>[128, 192, 256, 320]
                      .map((int b) => DropdownMenuItem<int>(value: b, child: Text('$b kbps')))
                      .toList(),
                  onChanged: (int? v) => unawaited(
                    controller.updateSettings(settings.copyWith(defaultBitrate: v ?? 192)),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const _SectionTitle('外观与编辑体验'),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.palette_outlined, color: scheme.primary, size: 20),
                    const SizedBox(width: 10),
                    const Text('主题外观'),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<AppThemeMode>(
                    showSelectedIcon: false,
                    selected: <AppThemeMode>{settings.themeMode},
                    onSelectionChanged: (Set<AppThemeMode> selected) => unawaited(
                      controller.updateSettings(settings.copyWith(themeMode: selected.first)),
                    ),
                    segments: AppThemeMode.values
                        .map((AppThemeMode m) =>
                            ButtonSegment<AppThemeMode>(value: m, label: Text(m.label)))
                        .toList(),
                  ),
                ),
                const Divider(height: 20),
                Row(
                  children: <Widget>[
                    Icon(Icons.screen_rotation_outlined, color: scheme.primary, size: 20),
                    const SizedBox(width: 10),
                    const Text('屏幕方向'),
                  ],
                ),
                const SizedBox(height: 4),
                Text('横屏下波形 / 多轨时间轴更宽，工具与编辑清单分栏显示。',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant)),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<AppOrientation>(
                    showSelectedIcon: false,
                    selected: <AppOrientation>{settings.orientation},
                    onSelectionChanged: (Set<AppOrientation> selected) => unawaited(
                      controller.updateSettings(
                          settings.copyWith(orientation: selected.first)),
                    ),
                    segments: const <ButtonSegment<AppOrientation>>[
                      ButtonSegment<AppOrientation>(
                          value: AppOrientation.system, label: Text('跟随')),
                      ButtonSegment<AppOrientation>(
                          value: AppOrientation.portrait, label: Text('竖屏')),
                      ButtonSegment<AppOrientation>(
                          value: AppOrientation.landscape, label: Text('横屏')),
                    ],
                  ),
                ),
                const Divider(height: 20),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.timeline_rounded),
                  title: const Text('滑轴吸附'),
                  subtitle: const Text('吸附到起点、终点与播放头'),
                  value: settings.snapEnabled,
                  onChanged: controller.setSnapEnabled,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        const _SectionTitle('数据与隐私'),
        Card(
          child: Column(
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.folder_copy_outlined),
                title: const Text('最近工程管理'),
                subtitle: const Text('查看、恢复或删除已保存的草稿'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => unawaited(Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => DraftManagePage(controller: controller)),
                )),
              ),
              ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: const Text('覆盖备份管理'),
                subtitle: const Text('覆盖源文件前自动备份，可一键恢复'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => unawaited(Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => BackupPage(controller: controller)),
                )),
              ),
              const ListTile(
                leading: Icon(Icons.lock_outline_rounded),
                title: Text('本地处理'),
                subtitle: Text('音频不上传、不联网，崩溃日志仅存本地'),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('本地崩溃日志'),
                subtitle: const Text('仅存应用私有目录，可查看或清除'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => unawaited(_showCrashLog(context)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const _SectionTitle('关于'),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
            child: Row(
              children: <Widget>[
                const BrandLogo(size: 56),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      BrandWordmark(color: scheme.onSurface, fontSize: 18),
                      const SizedBox(height: 6),
                      Text('v1.0.0 · 全本地音频工作台\n本应用由 AI 生成',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showCrashLog(BuildContext context) async {
    final String log = await CrashLogger.read();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('本地崩溃日志'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(child: Text(log.isEmpty ? '暂无异常记录' : log)),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () async {
              await CrashLogger.clear();
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('清除'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(text,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.primary)),
    );
  }
}
