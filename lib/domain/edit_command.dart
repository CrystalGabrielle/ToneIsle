/// 非破坏式编辑指令（PRD §5.4 / §8.4）。
/// 编辑只记录指令，导出时由原生引擎按序渲染 PCM，源文件中途永不被修改。
enum EditCommandType {
  keepRange,
  deleteRange,
  split,
  mute,
  gain,
  fadeIn,
  fadeOut,
  append,
  move,
  copyPaste,
}

extension EditCommandTypeX on EditCommandType {
  String get label => switch (this) {
        EditCommandType.keepRange => '保留选区',
        EditCommandType.deleteRange => '删除选区',
        EditCommandType.split => '分割',
        EditCommandType.mute => '静音选区',
        EditCommandType.gain => '音量增益',
        EditCommandType.fadeIn => '淡入',
        EditCommandType.fadeOut => '淡出',
        EditCommandType.append => '拼接合并',
        EditCommandType.move => '移动片段',
        EditCommandType.copyPaste => '复制粘贴',
      };
}

class EditCommand {
  const EditCommand({required this.type, this.params = const <String, num>{}});

  final EditCommandType type;
  final Map<String, num> params;
}
