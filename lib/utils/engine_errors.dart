/// 原生错误码 → 中文提示（PRD §8.3 错误码表）。
String engineErrorMessage(String code) => switch (code) {
      'E_UNSUPPORTED_CODEC' => '不支持的音频编码，请换一个文件试试',
      'E_CORRUPT_FILE' => '无法读取该音频（文件可能损坏或编码不受支持）',
      'E_URI_PERMISSION' => '原文件无法写入（权限已失效或文件被移动），请改用「另存为」，原文件保持不变',
      'E_NO_SPACE' => '存储空间不足，请清理空间或换用更低码率',
      'E_ENCODE_FAILED' => '编码失败，工程与选区已保留，可重试或更换格式',
      'E_CANCELLED' => '已取消导出',
      _ => '操作未完成，请重试',
    };

class EngineException implements Exception {
  const EngineException(this.code);

  final String code;

  String get message => engineErrorMessage(code);

  @override
  String toString() => code;
}
