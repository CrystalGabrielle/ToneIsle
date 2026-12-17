package com.toneisle.toneisle.audio

import android.content.Context
import android.net.Uri
import com.arthenica.ffmpegkit.FFmpegKit
import com.arthenica.ffmpegkit.FFprobeKit
import com.arthenica.ffmpegkit.ReturnCode
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.ExecutorService
import kotlin.math.abs

/** 文件探测与波形峰值计算（PRD §5.1 / §5.5）。全部在引擎单线程执行，不阻塞 UI。 */
class AudioProbe(
    private val context: Context,
    private val files: SafFileService,
    private val executor: ExecutorService,
) {
    fun probe(uriString: String, callback: (Map<String, Any?>?, String?) -> Unit) {
        executor.execute {
            try {
                val uri = Uri.parse(uriString)
                val safInput = AudioPaths.safParameter(context, uriString)
                val session = FFprobeKit.getMediaInformation(safInput)
                val info = session.mediaInformation
                if (info == null) {
                    callback(null, EngineErrors.E_CORRUPT_FILE)
                    return@execute
                }
                val stream = info.streams.firstOrNull { it.type == "audio" }
                    ?: run {
                        callback(null, EngineErrors.E_UNSUPPORTED_CODEC)
                        return@execute
                    }
                val durationMs = ((info.duration?.toDoubleOrNull() ?: 0.0) * 1000).toLong()
                if (durationMs <= 0) {
                    callback(null, EngineErrors.E_CORRUPT_FILE)
                    return@execute
                }
                val codec = stream.codec?.lowercase() ?: ""
                val layout = stream.channelLayout?.lowercase() ?: ""
                val data = mapOf<String, Any?>(
                    "uri" to uriString,
                    "displayName" to files.displayName(uri),
                    "durationMs" to durationMs,
                    "sampleRate" to (stream.sampleRate?.toIntOrNull() ?: 44100),
                    "channels" to if ("mono" in layout) 1 else 2,
                    "codec" to mapCodec(codec),
                    "sizeBytes" to files.size(uri),
                    "bitrateKbps" to ((info.bitrate?.toLongOrNull() ?: 0L) / 1000).toInt(),
                )
                callback(data, null)
            } catch (_: Exception) {
                callback(null, EngineErrors.E_UNKNOWN)
            }
        }
    }

    /**
     * 解码为 8kHz/单声道/16bit 的临时 PCM 文件后分块计算峰值包络。
     * 不把整段 PCM 读入内存；临时文件用完即删（PRD §7.1 内存策略）。
     */
    @Suppress("UNUSED_PARAMETER")
    fun peaks(
        uriString: String,
        bucketCount: Int,
        startMs: Long,
        endMs: Long,
        callback: (List<Double>?, String?) -> Unit,
    ) {
        executor.execute {
            val pcm = files.tempFile("pcm")
            try {
                val safInput = AudioPaths.safParameter(context, uriString)
                val args = mutableListOf(
                    "-y", "-hide_banner", "-loglevel", "error",
                    "-i", safInput,
                    "-vn", "-ac", "1", "-ar", "8000", "-f", "s16le",
                    pcm.absolutePath,
                )
                val session = FFmpegKit.executeWithArguments(args.toTypedArray())
                if (!ReturnCode.isSuccess(session.returnCode)) {
                    callback(null, EngineErrors.E_CORRUPT_FILE)
                    return@execute
                }
                callback(computePeaks(pcm, bucketCount), null)
            } catch (_: Exception) {
                callback(null, EngineErrors.E_UNKNOWN)
            } finally {
                pcm.delete()
            }
        }
    }

    private fun computePeaks(file: File, buckets: Int): List<Double> {
        val count = buckets.coerceIn(16, 4096)
        val result = MutableList(count) { 0.02 }
        val total = file.length()
        if (total < 2) return result
        val bytesPerBucket = (total.toDouble() / count / 2).coerceAtLeast(1.0) * 2
        val buffer = ByteArray(64 * 1024)
        var sampleIndex = 0L
        try {
            FileInputStream(file).use { input ->
                var read: Int
                while (input.read(buffer).also { read = it } > 0) {
                    var i = 0
                    while (i + 1 < read) {
                        val raw = (buffer[i].toInt() and 0xff) or ((buffer[i + 1].toInt() and 0xff) shl 8)
                        val amplitude = abs(raw.toShort().toInt()) / 32768.0
                        val bucket = (sampleIndex * 2 / bytesPerBucket).toInt().coerceIn(0, count - 1)
                        if (amplitude > result[bucket]) result[bucket] = amplitude
                        sampleIndex++
                        i += 2
                    }
                }
            }
        } catch (_: Exception) {
            return result
        }
        return result
    }

    private fun mapCodec(codec: String): String = when {
        "mp3" in codec -> "mp3"
        "aac" in codec -> "aac"
        "pcm" in codec || "wav" in codec -> "wav"
        "flac" in codec -> "flac"
        "vorbis" in codec || "opus" in codec -> "ogg"
        else -> "unknown"
    }
}
