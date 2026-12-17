package com.toneisle.toneisle.audio

import android.content.Context
import android.net.Uri
import com.arthenica.ffmpegkit.FFmpegKitConfig
import java.io.File

/**
 * 音频来源统一解析（PRD §5.1 / §8.5）：
 * - content:// → SAF 参数（FFmpegKitConfig 映射到管道 fd）
 * - 其余（应用私有目录的录音产物，file:// 或绝对路径）→ 直接按本地文件读写
 *
 * 这样内置录音产生的 .m4a 无需 FileProvider 即可复用同一套 probe / peaks / 导出链路。
 */
object AudioPaths {
    fun isLocal(uriString: String): Boolean = !uriString.startsWith("content://")

    fun isLocal(uri: Uri): Boolean = uri.scheme == null || uri.scheme == "file"

    fun fileOf(uriString: String): File =
        if (uriString.startsWith("file://")) {
            File(Uri.parse(uriString).path ?: uriString.removePrefix("file://"))
        } else {
            File(uriString)
        }

    fun fileOf(uri: Uri): File =
        if (uri.scheme == "file") File(uri.path ?: uri.toString()) else File(uri.toString())

    /** FFmpeg 的 -i 参数：content URI 走 SAF，本地文件直接给绝对路径。 */
    fun safParameter(context: Context, uriString: String): String =
        if (isLocal(uriString)) {
            fileOf(uriString).absolutePath
        } else {
            FFmpegKitConfig.getSafParameterForRead(context, Uri.parse(uriString))
        }
}
