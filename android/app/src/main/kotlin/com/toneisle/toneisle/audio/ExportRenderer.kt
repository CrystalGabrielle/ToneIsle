package com.toneisle.toneisle.audio

import android.content.Context
import android.net.Uri
import com.arthenica.ffmpegkit.FFmpegKit
import com.arthenica.ffmpegkit.FFmpegSession
import com.arthenica.ffmpegkit.FFprobeKit
import com.arthenica.ffmpegkit.ReturnCode
import com.arthenica.ffmpegkit.Statistics
import java.io.File
import java.util.Locale
import java.util.concurrent.ExecutorService
import kotlin.math.max

/**
 * 导出渲染与事务性写回（PRD §5.2.2、§5.3.2、§7.1）。
 *
 * 流程：选区解码 → 效果滤镜 → 编码到私有临时文件 → 重新探测校验
 * → 覆盖时先备份 → 原子写回目标 URI → 失败回滚，绝不留下半截文件。
 */
class ExportRenderer(
    private val context: Context,
    private val files: SafFileService,
    private val executor: ExecutorService,
) {
    @Volatile
    private var activeSessionId: Long = -1

    @Volatile
    private var lastProgressAt = 0L

    @Volatile
    private var lastLog: String? = null

    /** 上一次试听产物：再次试听或引擎释放时清理，避免缓存目录堆积。 */
    @Volatile
    private var lastPreviewFile: File? = null

    fun export(spec: Map<*, *>, callback: (String?, String?) -> Unit) {
        executor.execute {
            val startMs = number(spec["startMs"])
            val endMs = number(spec["endMs"])
            val durationMs = endMs - startMs
            val format = spec["format"] as? String ?: "mp3"
            val extension = when (format) {
                "aac" -> "m4a"
                "wav" -> "wav"
                else -> "mp3"
            }
            val output = files.tempFile(extension)
            // 所有结束路径（成功/失败/取消/参数错误）统一停止前台服务。
            val wrapped: (String?, String?) -> Unit = { uri, error ->
                if (error != null) emitError(error)
                ExportForegroundService.stop(context)
                callback(uri, error)
            }
            ExportForegroundService.start(context)
            try {
                val tracks = mixTracks(spec)
                if (tracks.isEmpty() && durationMs < 100) {
                    wrapped(null, EngineErrors.E_CORRUPT_FILE)
                    return@execute
                }
                if (files.freeBytes() < 8L * 1024 * 1024) {
                    wrapped(null, EngineErrors.E_NO_SPACE)
                    return@execute
                }
                val safInput = if (tracks.isEmpty()) {
                    val sourceUri = spec["sourceUri"] as? String
                        ?: spec["targetUri"] as? String
                        ?: run {
                            wrapped(null, EngineErrors.E_URI_PERMISSION)
                            return@execute
                        }
                    AudioPaths.safParameter(context, sourceUri)
                } else {
                    ""
                }
                val args = buildArguments(safInput, output, spec, startMs, endMs, tracks)
                if (args.isEmpty()) {
                    wrapped(null, EngineErrors.E_CORRUPT_FILE)
                    return@execute
                }
                val progressTotalMs = if (tracks.isNotEmpty()) {
                    mixDurationMs(tracks)
                } else {
                    outputDurationMs(spec["segments"], durationMs, speedOf(spec))
                }
                lastProgressAt = 0L
                lastLog = null
                val session = FFmpegKit.executeWithArgumentsAsync(
                    args,
                    { completed -> finish(completed, output, spec, extension, wrapped) },
                    { log -> lastLog = log.message },
                    { statistics -> onStatistics(statistics, progressTotalMs) },
                )
                activeSessionId = session.sessionId
            } catch (_: Exception) {
                output.delete()
                emitError(EngineErrors.E_ENCODE_FAILED)
                wrapped(null, EngineErrors.E_ENCODE_FAILED)
            }
        }
    }

    fun cancel(taskId: String) {
        val id = activeSessionId
        if (id >= 0) FFmpegKit.cancel(id)
    }

    fun restoreBackup(projectId: String): Boolean = files.restoreBackup(projectId)

    fun writeBack(targetUri: String, tempPath: String, overwrite: Boolean): Boolean =
        writeBackInternal(Uri.parse(targetUri), File(tempPath), overwrite, "manual", tempPath.substringAfterLast('.'))

    private fun buildArguments(
        safInput: String,
        output: File,
        spec: Map<*, *>,
        startMs: Long,
        endMs: Long,
        tracks: List<Map<*, *>>,
    ): Array<String> {
        if (tracks.isNotEmpty()) return buildMixArguments(tracks, output, spec, preview = false)
        return buildSingleArguments(safInput, output, spec, startMs, endMs)
    }

    private fun buildSingleArguments(
        safInput: String,
        output: File,
        spec: Map<*, *>,
        startMs: Long,
        endMs: Long,
    ): Array<String> {
        val format = spec["format"] as? String ?: "mp3"
        val bitrate = number(spec["bitrateKbps"]).toInt().coerceIn(64, 320)
        val sampleRate = number(spec["sampleRate"]).toInt()
        val channels = number(spec["channels"]).toInt()
        val durationSec = (endMs - startMs) / 1000.0
        val speed = speedOf(spec)
        val outputSec = outputDurationMs(spec["segments"], endMs - startMs, speed) / 1000.0
        val segments = (spec["segments"] as? List<*>)?.filterIsInstance<Map<*, *>>()
        val hasSegments = !segments.isNullOrEmpty()
        val args = mutableListOf("-y", "-hide_banner", "-loglevel", "error")
        // 无编辑指令时走 -ss/-t 快速裁剪；有编辑指令时用原始时间轴上的 aselect 精确选段。
        if (!hasSegments) args.addAll(listOf("-ss", seconds(startMs)))
        args.addAll(listOf("-i", safInput))
        if (!hasSegments) args.addAll(listOf("-t", String.format(Locale.US, "%.3f", durationSec)))
        args.add("-vn")

        val commands = spec["commands"] as? List<*>
        val filters = mutableListOf<String>()
        filters.addAll(preSelectionEffects(commands))
        if (hasSegments) {
            val expression = segments!!.joinToString("+") { segment ->
                "between(t,${seconds(number(segment["startMs"]))},${seconds(number(segment["endMs"]))})"
            }
            filters.add("aselect='$expression',asetpts=N/SR/TB")
        }
        // atempo 位于选段之后、淡入淡出之前：效果时间轴即最终输出时间轴。
        if (speed != 1.0) filters.add("atempo=${String.format(Locale.US, "%.3f", speed)}")
        filters.addAll(postSelectionEffects(commands, outputSec))
        if (filters.isNotEmpty()) {
            args.add("-af")
            args.add(filters.joinToString(","))
        }
        when (format) {
            "aac" -> {
                args.addAll(listOf("-c:a", "aac", "-b:a", "${bitrate}k"))
            }
            "wav" -> args.addAll(listOf("-c:a", "pcm_s16le"))
            else -> args.addAll(listOf("-c:a", "libmp3lame", "-b:a", "${bitrate}k"))
        }
        if (sampleRate > 0) args.addAll(listOf("-ar", sampleRate.toString()))
        if (channels > 0) args.addAll(listOf("-ac", channels.toString()))
        args.add(output.absolutePath)
        return args.toTypedArray()
    }

    // ---------- 多轨合成（PRD §14） ----------

    /** 试听：把当前多轨参数渲染成一个私有目录的临时 m4a，交给 AudioPlayer 播放。 */
    fun preview(spec: Map<*, *>, callback: (String?, String?) -> Unit) {
        executor.execute {
            val tracks = mixTracks(spec)
            if (tracks.isEmpty()) {
                callback(null, EngineErrors.E_CORRUPT_FILE)
                return@execute
            }
            lastPreviewFile?.let { previous -> if (previous.exists()) previous.delete() }
            val output = files.tempFile("m4a")
            lastPreviewFile = output
            try {
                val args = buildMixArguments(tracks, output, spec, preview = true)
                if (args.isEmpty()) {
                    output.delete()
                    lastPreviewFile = null
                    callback(null, EngineErrors.E_CORRUPT_FILE)
                    return@execute
                }
                val session = FFmpegKit.executeWithArguments(args)
                if (!ReturnCode.isSuccess(session.returnCode)) {
                    output.delete()
                    lastPreviewFile = null
                    callback(null, EngineErrors.fromLog(session.output))
                    return@execute
                }
                callback(output.absolutePath, null)
            } catch (_: Exception) {
                output.delete()
                lastPreviewFile = null
                callback(null, EngineErrors.E_ENCODE_FAILED)
            }
        }
    }

    fun releasePreview() {
        lastPreviewFile?.let { previous -> if (previous.exists()) previous.delete() }
        lastPreviewFile = null
    }

    private fun mixTracks(spec: Map<*, *>): List<Map<*, *>> =
        (spec["tracks"] as? List<*>)?.filterIsInstance<Map<*, *>>()?.take(8) ?: emptyList()

    /** 混音输入链：一条音轨可展开成多个独立片段（PRD §14.6）。 */
    private data class MixInput(
        val uri: String,
        val startMs: Long,
        val clipMs: Long,
        val offsetMs: Long,
        val gainDb: Double,
        val fadeInMs: Long,
        val fadeOutMs: Long,
        val muted: Boolean,
    )

    companion object {
        private const val MAX_MIX_INPUTS = 32
    }

    /**
     * 展开 tracks[*].clips；无 clips 字段时按旧版「一轨一片段」契约兼容。
     * 轨级静音/增益与片段级静音/增益叠加；静音片段仍参与时长计算，但不产生输入链。
     */
    private fun mixClips(tracks: List<Map<*, *>>): List<MixInput> {
        val result = mutableListOf<MixInput>()
        for (track in tracks) {
            val uri = track["uri"]?.toString() ?: continue
            if (uri.isEmpty()) continue
            val trackMuted = track["muted"] == true
            val trackGain = double(track["gainDb"], 0.0)
            val rawClips = (track["clips"] as? List<*>)?.filterIsInstance<Map<*, *>>()
            if (rawClips.isNullOrEmpty()) {
                val start = number(track["startMs"]).coerceAtLeast(0)
                val clipMs = (number(track["endMs"]) - start).coerceAtLeast(100)
                result.add(
                    MixInput(
                        uri, start, clipMs,
                        number(track["offsetMs"]).coerceAtLeast(0),
                        trackGain,
                        number(track["fadeInMs"]),
                        number(track["fadeOutMs"]),
                        trackMuted,
                    ),
                )
            } else {
                for (clip in rawClips) {
                    val start = number(clip["startMs"]).coerceAtLeast(0)
                    val clipMs = (number(clip["endMs"]) - start).coerceAtLeast(100)
                    val clipUri = clip["uri"]?.toString()?.takeIf { it.isNotEmpty() } ?: uri
                    result.add(
                        MixInput(
                            clipUri, start, clipMs,
                            number(clip["offsetMs"]).coerceAtLeast(0),
                            trackGain + double(clip["gainDb"], 0.0),
                            number(clip["fadeInMs"]),
                            number(clip["fadeOutMs"]),
                            trackMuted || clip["muted"] == true,
                        ),
                    )
                    if (result.size >= MAX_MIX_INPUTS) break
                }
            }
            if (result.size >= MAX_MIX_INPUTS) break
        }
        return result.take(MAX_MIX_INPUTS)
    }

    /** 合成结果总时长：所有片段中最靠后的结束点（含静音片段）。 */
    private fun mixDurationMs(tracks: List<Map<*, *>>): Long =
        mixClips(tracks).maxOfOrNull { clip -> clip.offsetMs + clip.clipMs }
            ?.coerceAtLeast(100) ?: 100L

    /**
     * 多输入 filter_complex：每个片段独立跳读 → 统一格式 → 按源片段精确截断 →
     * 按 offset 延迟 → 增益/淡入淡出 → 补齐到总时长 → amix 叠加 → 限幅防削波。
     */
    private fun buildMixArguments(
        tracks: List<Map<*, *>>,
        output: File,
        spec: Map<*, *>,
        preview: Boolean,
    ): Array<String> {
        val clips = mixClips(tracks)
        val totalMs = clips.maxOfOrNull { clip -> clip.offsetMs + clip.clipMs }
            ?.coerceAtLeast(100) ?: 100L
        val totalSec = totalMs / 1000.0
        val args = mutableListOf("-y", "-hide_banner", "-loglevel", "error")
        val chains = mutableListOf<String>()
        val labels = mutableListOf<String>()
        var index = 0
        for (clip in clips) {
            if (clip.muted) continue
            // -ss/-t 只用于输入侧跳读；SAF 管道下 -t 不保证精确，滤镜里的 atrim 才负责精确截断。
            args.addAll(listOf("-ss", seconds(clip.startMs), "-t", seconds(clip.clipMs + 1000)))
            args.addAll(listOf("-i", AudioPaths.safParameter(context, clip.uri)))
            val filters = mutableListOf<String>()
            filters.add("aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo")
            filters.add("atrim=0:${fmt(clip.clipMs / 1000.0)}")
            filters.add("asetpts=PTS-STARTPTS")
            if (clip.offsetMs > 0) filters.add("adelay=${clip.offsetMs}:all=1")
            val gain = clip.gainDb.coerceIn(-60.0, 24.0)
            if (gain != 0.0) filters.add("volume=${fmt(gain)}dB")
            val fadeIn = clip.fadeInMs.coerceIn(0, clip.clipMs)
            if (fadeIn > 0) {
                filters.add(
                    "afade=t=in:st=${fmt(clip.offsetMs / 1000.0)}:d=${fmt(fadeIn / 1000.0)}",
                )
            }
            val fadeOut = clip.fadeOutMs.coerceIn(0, clip.clipMs)
            if (fadeOut > 0) {
                filters.add(
                    "afade=t=out:st=${fmt((clip.offsetMs + clip.clipMs - fadeOut) / 1000.0)}" +
                        ":d=${fmt(fadeOut / 1000.0)}",
                )
            }
            filters.add("apad")
            filters.add("atrim=0:${fmt(totalSec)}")
            filters.add("asetpts=PTS-STARTPTS")
            val label = "tk$index"
            chains.add("[$index:a]${filters.joinToString(",")}[$label]")
            labels.add("[$label]")
            index++
        }
        if (index == 0) return emptyArray()
        chains.add(
            "${labels.joinToString("")}amix=inputs=$index:duration=longest:normalize=0," +
                "alimiter=limit=0.95[mixout]",
        )
        args.addAll(listOf("-filter_complex", chains.joinToString(";"), "-map", "[mixout]", "-vn"))
        val format = if (preview) "aac" else (spec["format"] as? String ?: "mp3")
        val bitrate = number(spec["bitrateKbps"]).toInt().coerceIn(64, 320)
        when (format) {
            "aac" -> args.addAll(listOf("-c:a", "aac", "-b:a", "${bitrate}k"))
            "wav" -> args.addAll(listOf("-c:a", "pcm_s16le"))
            else -> args.addAll(listOf("-c:a", "libmp3lame", "-b:a", "${bitrate}k"))
        }
        val sampleRate = if (preview) 44100 else number(spec["sampleRate"]).toInt()
        val channels = if (preview) 2 else number(spec["channels"]).toInt()
        if (sampleRate > 0) args.addAll(listOf("-ar", sampleRate.toString()))
        if (channels > 0) args.addAll(listOf("-ac", channels.toString()))
        args.add(output.absolutePath)
        return args.toTypedArray()
    }

    private fun fmt(value: Double): String = String.format(Locale.US, "%.3f", value)

    /** 基于源时间轴的效果：增益、选区静音（在 aselect 之前执行）。 */
    private fun preSelectionEffects(commands: List<*>?): List<String> {
        if (commands == null) return emptyList()
        val filters = mutableListOf<String>()
        for (raw in commands) {
            val command = raw as? Map<*, *> ?: continue
            val params = command["params"] as? Map<*, *> ?: emptyMap<Any?, Any?>()
            when (command["type"]?.toString()) {
                "gain" -> filters.add("volume=${String.format(Locale.US, "%.1f", double(params["db"], 3.0))}dB")
                "mute" -> filters.add(
                    "volume=0:enable='between(t,${seconds(number(params["startMs"]))}," +
                        "${seconds(number(params["endMs"]))})'",
                )
            }
        }
        return filters
    }

    /** 基于输出时间轴的效果：淡入淡出（在 asetpts 之后执行）。 */
    private fun postSelectionEffects(commands: List<*>?, durationSec: Double): List<String> {
        if (commands == null) return emptyList()
        val filters = mutableListOf<String>()
        for (raw in commands) {
            val command = raw as? Map<*, *> ?: continue
            val params = command["params"] as? Map<*, *> ?: emptyMap<Any?, Any?>()
            val fade = double(params["seconds"], 1.5).coerceIn(0.1, 30.0)
            when (command["type"]?.toString()) {
                "fadeIn" -> filters.add("afade=t=in:ss=0:d=${String.format(Locale.US, "%.2f", fade)}")
                "fadeOut" -> filters.add(
                    "afade=t=out:st=${String.format(Locale.US, "%.2f", max(0.0, durationSec - fade))}" +
                        ":d=${String.format(Locale.US, "%.2f", fade)}",
                )
            }
        }
        return filters
    }

    private fun outputDurationMs(rawSegments: Any?, fallback: Long, speed: Double): Long {
        val segments = (rawSegments as? List<*>)?.filterIsInstance<Map<*, *>>()
        val base = if (segments.isNullOrEmpty()) {
            fallback
        } else {
            segments.sumOf { segment ->
                (number(segment["endMs"]) - number(segment["startMs"])).coerceAtLeast(0)
            }.coerceAtLeast(1)
        }
        return (base / speed).toLong().coerceAtLeast(1)
    }

    private fun speedOf(spec: Map<*, *>): Double = double(spec["speed"], 1.0).coerceIn(0.5, 2.0)

    private fun seconds(milliseconds: Long): String =
        String.format(Locale.US, "%.3f", milliseconds / 1000.0)

    private fun double(value: Any?, fallback: Double): Double =
        (value as? Number)?.toDouble() ?: fallback

    private fun onStatistics(statistics: Statistics, durationMs: Long) {
        val now = System.currentTimeMillis()
        if (now - lastProgressAt < 100) return
        lastProgressAt = now
        val progress = (statistics.time / durationMs.toDouble()).coerceIn(0.0, 0.99)
        EngineEventHub.emit(
            "exportProgress",
            mapOf("progress" to progress, "taskId" to activeSessionId.toString()),
        )
        ExportForegroundService.progress(context, (progress * 100).toInt())
    }

    private fun finish(
        session: FFmpegSession,
        output: File,
        spec: Map<*, *>,
        extension: String,
        callback: (String?, String?) -> Unit,
    ) {
        val code = session.returnCode
        if (ReturnCode.isCancel(code)) {
            output.delete()
            emitError(EngineErrors.E_CANCELLED)
            callback(null, EngineErrors.E_CANCELLED)
            return
        }
        if (!ReturnCode.isSuccess(code)) {
            output.delete()
            val error = EngineErrors.fromLog(lastLog ?: session.output)
            emitError(error)
            callback(null, error)
            return
        }
        // 写回前做一次可读性校验，避免半截文件覆盖源文件。
        val duration = try {
            (FFprobeKit.getMediaInformation(output.absolutePath)
                .mediaInformation?.duration?.toDoubleOrNull() ?: 0.0)
        } catch (_: Exception) {
            0.0
        }
        if (duration <= 0) {
            output.delete()
            emitError(EngineErrors.E_ENCODE_FAILED)
            callback(null, EngineErrors.E_ENCODE_FAILED)
            return
        }
        val targetUri = spec["targetUri"] as? String
        val overwrite = spec["strategy"] == "overwrite"
        val projectId = spec["projectId"] as? String ?: "default"
        val finalUri = if (targetUri.isNullOrEmpty()) {
            output.absolutePath
        } else if (writeBackInternal(Uri.parse(targetUri), output, overwrite, projectId, extension)) {
            targetUri
        } else {
            output.delete()
            emitError(EngineErrors.E_URI_PERMISSION)
            callback(null, EngineErrors.E_URI_PERMISSION)
            return
        }
        EngineEventHub.emit(
            "exportDone",
            mapOf("taskId" to session.sessionId.toString(), "uri" to finalUri),
        )
        callback(finalUri, null)
        if (targetUri != null) output.delete()
    }

    private fun writeBackInternal(
        uri: Uri,
        output: File,
        overwrite: Boolean,
        projectId: String,
        extension: String,
    ): Boolean {
        if (overwrite) {
            if (!files.isWritable(uri)) return false
            val backup = files.createBackup(uri, projectId, extension) ?: return false
            if (!files.writeFileToUri(output, uri)) {
                // 失败回滚到备份，保证源文件完好（PRD §7.1 事务性写回）。
                files.writeFileToUri(backup, uri)
                return false
            }
        } else if (!files.writeFileToUri(output, uri)) {
            return false
        }
        return true
    }

    private fun emitError(code: String) {
        EngineEventHub.emit("exportError", mapOf("message" to code, "taskId" to activeSessionId.toString()))
    }

    private fun number(value: Any?): Long = (value as? Number)?.toLong() ?: 0L
}
