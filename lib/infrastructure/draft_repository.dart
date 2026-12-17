import '../domain/audio_project.dart';

/// 工程草稿仓库（PRD §5.2.3 / §8.5）。
/// 只存 URI 引用 + 编辑指令，不存音频数据，崩溃后可秒级恢复。
abstract interface class DraftRepository {
  Future<void> save(AudioProject project);
  Future<AudioProject?> load(String id);
  Future<List<AudioProject>> recent();
  Future<void> remove(String id);
}

/// 骨架阶段的内存实现。
/// TODO(M2): 换成基于 path_provider 私有目录的 JSON 实现（schemaVersion 迁移、
/// 自动保存防抖、dirty 标记与崩溃恢复提示）。
class InMemoryDraftRepository implements DraftRepository {
  InMemoryDraftRepository();

  final Map<String, AudioProject> _store = <String, AudioProject>{};

  @override
  Future<void> save(AudioProject project) async {
    _store[project.id] = project;
  }

  @override
  Future<AudioProject?> load(String id) async => _store[id];

  @override
  Future<List<AudioProject>> recent() async {
    final List<AudioProject> list = _store.values.toList()
      ..sort((AudioProject a, AudioProject b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list;
  }

  @override
  Future<void> remove(String id) async {
    _store.remove(id);
  }
}
