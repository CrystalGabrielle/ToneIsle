import '../utils/time_format.dart';

/// 编辑操作的类型，用于界面上的图标、配色与语义标签（PRD §16.1）。
///
/// 领域层不依赖 Flutter：UI 层根据 [ActionKind] 映射到图标与颜色。
enum ActionKind {
  delete,
  mute,
  keep,
  gain,
  fadeIn,
  fadeOut,
  split,
  copy,
  paste,
  duplicate,
  selectAll,
  clearSelection,
  cancel,
  undo,
  redo,
  add,
  remove,
  zoom,
  info,
}

extension ActionKindX on ActionKind {
  String get label => switch (this) {
        ActionKind.delete => '删除选区',
        ActionKind.mute => '静音选区',
        ActionKind.keep => '保留选区',
        ActionKind.gain => '音量增益',
        ActionKind.fadeIn => '淡入',
        ActionKind.fadeOut => '淡出',
        ActionKind.split => '分割',
        ActionKind.copy => '复制',
        ActionKind.paste => '粘贴',
        ActionKind.duplicate => '复制片段',
        ActionKind.selectAll => '全选',
        ActionKind.clearSelection => '清除选区',
        ActionKind.cancel => '已取消',
        ActionKind.undo => '已撤销',
        ActionKind.redo => '已重做',
        ActionKind.add => '已添加',
        ActionKind.remove => '已移除',
        ActionKind.zoom => '缩放视图',
        ActionKind.info => '提示',
      };

  /// 破坏性/静音类操作需要更醒目的强调色。
  bool get destructive => this == ActionKind.delete || this == ActionKind.remove;
  bool get reversible =>
      this != ActionKind.undo &&
      this != ActionKind.redo &&
      this != ActionKind.cancel &&
      this != ActionKind.info &&
      this != ActionKind.zoom;
}

/// 一次可见的编辑操作记录：驱动反馈条、操作历史与波形标记。
class ActionRecord {
  const ActionRecord({
    required this.kind,
    required this.title,
    this.detail = '',
    this.startMs,
    this.endMs,
    this.undoable = false,
  });

  final ActionKind kind;
  /// 主文案，例如「已删除选区」。
  final String title;
  /// 副文案，例如参数值、作用片段数。
  final String detail;
  final int? startMs;
  final int? endMs;
  /// 反馈条是否展示「撤销」按钮。
  final bool undoable;

  bool get hasRange => startMs != null && endMs != null && endMs! > startMs!;

  String get rangeLabel => hasRange
      ? '${formatTimecode(startMs!)} → ${formatTimecode(endMs!)}'
      : '';

  String get durationLabel =>
      hasRange ? formatTimecode(endMs! - startMs!) : '';
}
