/// 音频编码类型。需求中的「acc」按标准写法统一为 aac（PRD §5.1.2）。
enum AudioCodec { mp3, aac, wav, flac, ogg, unknown }

extension AudioCodecX on AudioCodec {
  String get label => switch (this) {
        AudioCodec.mp3 => 'MP3',
        AudioCodec.aac => 'AAC / M4A',
        AudioCodec.wav => 'WAV',
        AudioCodec.flac => 'FLAC',
        AudioCodec.ogg => 'OGG',
        AudioCodec.unknown => '未知编码',
      };
}

/// 源文件描述。以 SAF `content://` URI 为唯一标识，源文件默认永不修改。
class AudioSource {
  const AudioSource({
    required this.uri,
    required this.displayName,
    required this.durationMs,
    required this.sampleRate,
    required this.channels,
    required this.codec,
    required this.sizeBytes,
    this.bitrateKbps = 0,
  });

  final String uri;
  final String displayName;
  final int durationMs;
  final int sampleRate;
  final int channels;
  final AudioCodec codec;
  final int sizeBytes;
  final int bitrateKbps;

  String get channelLabel => channels == 1 ? '单声道' : '立体声';
  String get sampleRateLabel => '${(sampleRate / 1000).toStringAsFixed(1)} kHz';

  /// 骨架演示数据；M1 由 AudioEngine.probe(uri) 返回真实元数据。
  factory AudioSource.demo({
    String name = '会议录音.mp3',
    int durationMs = 225200,
    AudioCodec codec = AudioCodec.mp3,
  }) {
    return AudioSource(
      uri: 'content://com.toneisle.demo/$name',
      displayName: name,
      durationMs: durationMs,
      sampleRate: 44100,
      channels: 2,
      codec: codec,
      sizeBytes: (durationMs / 1000 * 24000).round(),
      bitrateKbps: 192,
    );
  }
}
