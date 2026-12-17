# 第三方声明

音屿自身的 Dart、Kotlin 与文档以 [MIT License](LICENSE) 发布。安装包会动态链接下面这些库，它们不在 MIT 许可范围内。分发 APK 时必须保留这些声明，并遵守各自的许可证。

## FFmpegKit Audio

- 构件：`com.arthenica:ffmpeg-kit-audio:6.0-2`
- 许可证：GNU Lesser General Public License v3.0（LGPL-3.0）
- 来源：<https://github.com/arthenica/ffmpeg-kit>
- 说明：官方 Maven Central 已不再提供该构件，本仓库的 Gradle 配置从阿里云公共镜像拉取同一版本。包内包含 FFmpeg，并启用 lame、libilbc、libvorbis、opencore-amr、opus、shine、soxr、speex、twolame、vo-amrwbenc。
- 合规：本应用通过 JNI / 动态库调用 FFmpegKit，不把 FFmpeg 源码并入应用源码。LGPL-3.0 允许应用自身使用 MIT。分发二进制时需要让接收者能够替换其中的 LGPL 库，并提供对应库的许可证与源码获取方式。FFmpegKit 6.0 的源码位于上述仓库。

包内随附的主要许可证（以 AAR `res/raw/license*.txt` 为准）：

| 组件 | 许可证 |
| --- | --- |
| FFmpegKit / FFmpeg（本 audio 包） | LGPL-3.0 |
| LAME（libmp3lame） | LGPL-2.0 |
| TwoLAME | LGPL-2.1 |
| libsndfile | LGPL-2.1 |
| libvorbis / libogg | BSD-3-Clause |
| Opus | BSD-3-Clause |
| Speex | BSD-3-Clause |
| libsoxr | LGPL-2.1 |
| Shine | LGPL / 见包内文本 |
| opencore-amr | Apache-2.0 |
| vo-amrwbenc | Apache-2.0 |
| libilbc | BSD-3-Clause |
| libiconv | LGPL-2.1 |
| cpu_features | Apache-2.0 |

## Flutter 与 Dart 包

- Flutter SDK、Dart SDK：BSD-3-Clause
- `path_provider`、`cupertino_icons`：BSD-3-Clause（Flutter 团队维护）

这些包由 `pubspec.yaml` 声明，具体版本以 `pubspec.lock` 为准。
