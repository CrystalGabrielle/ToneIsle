package com.toneisle.toneisle.audio

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.sqrt

/**
 * 内置录音（PRD F-14）：MediaRecorder 录 AAC/M4A 到应用私有目录，
 * 产物可直接进入剪辑链路，也可通过 SAF 另存到设备。
 *
 * 只在本通道持有录音器；Activity 销毁时 release，避免麦克风句柄泄漏。
 */
class RecorderChannel(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL)
    private var recorder: MediaRecorder? = null
    private var current: File? = null
    private var startedAtMs = 0L
    private var pausedTotalMs = 0L
    private var pausedAtMs = 0L
    private var paused = false
    private var pendingStart: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "start" -> start(result)
                "pause" -> result.success(pause())
                "resume" -> result.success(resume())
                "stop" -> result.success(stop())
                "discard" -> result.success(discard())
                "amplitude" -> result.success(amplitude())
                "elapsedMs" -> result.success(elapsedMs())
                "isRecording" -> result.success(recorder != null)
                "list" -> result.success(list())
                "delete" -> result.success(delete(call.argument<String>("path") ?: ""))
                "rename" -> result.success(
                    rename(call.argument<String>("path") ?: "", call.argument<String>("name") ?: ""),
                )
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.error(EngineErrors.E_UNKNOWN, "录音操作失败", null)
        }
    }

    /** 运行时权限：拒绝时回 E_PERMISSION_DENIED，由 Dart 侧给出可读引导。 */
    private fun start(result: MethodChannel.Result) {
        val running = recorder
        if (running != null) {
            result.success(current?.toMap(elapsedMs()))
            return
        }
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            if (pendingStart != null) {
                result.error(EngineErrors.E_UNKNOWN, "正在等待麦克风权限", null)
                return
            }
            pendingStart = result
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQ_RECORD_AUDIO)
            return
        }
        result.success(doStart())
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQ_RECORD_AUDIO) return
        val result = pendingStart ?: return
        pendingStart = null
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            result.success(doStart())
        } else {
            result.error("E_PERMISSION_DENIED", "麦克风权限未授予", null)
        }
    }

    private fun doStart(): Map<String, Any?>? {
        return try {
            val dir = recordingsDir() ?: return null
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.CHINA).format(Date())
            val file = File(dir, "录音_$stamp.m4a")
            val r = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(activity)
            } else {
                MediaRecorder()
            }
            r.apply {
                setAudioSource(MediaRecorder.AudioSource.MIC)
                setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                setAudioSamplingRate(44100)
                setAudioEncodingBitRate(128000)
                setAudioChannels(1)
                setOutputFile(file.absolutePath)
                prepare()
                start()
            }
            recorder = r
            current = file
            startedAtMs = System.currentTimeMillis()
            pausedTotalMs = 0L
            pausedAtMs = 0L
            paused = false
            file.toMap(0L)
        } catch (_: Exception) {
            releaseQuietly()
            current?.delete()
            current = null
            null
        }
    }

    private fun pause(): Boolean {
        val r = recorder ?: return false
        if (paused) return true
        return try {
            r.pause()
            pausedAtMs = System.currentTimeMillis()
            paused = true
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun resume(): Boolean {
        val r = recorder ?: return false
        if (!paused) return true
        return try {
            r.resume()
            pausedTotalMs += System.currentTimeMillis() - pausedAtMs
            paused = false
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun stop(): Map<String, Any?>? {
        val r = recorder ?: return null
        val duration = elapsedMs()
        val file = current
        return try {
            if (paused) r.resume() // 部分机型不允许在暂停态直接 stop
            r.stop()
            r.release()
            recorder = null
            current = null
            paused = false
            if (file == null || !file.exists() || file.length() < 1024) {
                file?.delete()
                null
            } else {
                file.toMap(duration)
            }
        } catch (_: Exception) {
            releaseQuietly()
            file?.delete()
            null
        }
    }

    /** 放弃本次录音：立即释放并删除未成型文件。 */
    private fun discard(): Boolean {
        val r = recorder ?: return true
        val file = current
        return try {
            if (paused) r.resume()
            r.stop()
            true
        } catch (_: Exception) {
            true
        } finally {
            releaseQuietly()
            file?.delete()
        }
    }

    private fun elapsedMs(): Long {
        val r = recorder ?: return 0L
        val end = if (paused) pausedAtMs else System.currentTimeMillis()
        return (end - startedAtMs - pausedTotalMs).coerceAtLeast(0L)
    }

    /** 归一化电平：MediaRecorder.maxAmplitude 上限约 32767，开方后视觉更线性。 */
    private fun amplitude(): Double {
        val r = recorder ?: return 0.0
        return try {
            sqrt((r.maxAmplitude / 32767.0).coerceIn(0.0, 1.0))
        } catch (_: Exception) {
            0.0
        }
    }

    private fun list(): List<Map<String, Any?>> {
        val dir = recordingsDir() ?: return emptyList()
        return (dir.listFiles() ?: emptyArray())
            .filter { it.isFile && it.name.endsWith(".m4a", ignoreCase = true) && it.length() > 0 }
            .sortedByDescending { it.lastModified() }
            .map { it.toMap(0L) }
    }

    private fun delete(path: String): Boolean = try {
        val file = File(path)
        onlyRecordings(file) && (!file.exists() || file.delete())
    } catch (_: Exception) {
        false
    }

    /** 重命名：禁止路径穿越，非法字符替换，固定 .m4a 后缀。 */
    private fun rename(path: String, name: String): Map<String, Any?>? {
        return try {
            val file = File(path)
            if (!onlyRecordings(file) || !file.exists()) return null
            val clean = name.trim()
                .replace(Regex("[/\\\\:*?\"<>|]"), "_")
                .removeSuffix(".m4a")
                .take(60)
            if (clean.isEmpty()) return null
            var target = File(file.parent, "$clean.m4a")
            var suffix = 1
            while (target.exists() && target.absolutePath != file.absolutePath) {
                target = File(file.parent, "${clean}_$suffix.m4a")
                suffix++
            }
            if (!file.renameTo(target)) return null
            target.toMap(0L)
        } catch (_: Exception) {
            null
        }
    }

    private fun recordingsDir(): File? {
        val dir = File(activity.filesDir, "recordings")
        return if (dir.exists() || dir.mkdirs()) dir else null
    }

    /** 所有删除/重命名只允许作用于录音目录，避免误伤其他私有文件。 */
    private fun onlyRecordings(file: File): Boolean =
        file.parentFile?.absolutePath == File(activity.filesDir, "recordings").absolutePath

    private fun releaseQuietly() {
        try {
            recorder?.release()
        } catch (_: Exception) {
        }
        recorder = null
        current = null
        paused = false
    }

    fun release() {
        releaseQuietly()
        pendingStart = null
    }

    private fun File.toMap(durationMs: Long): Map<String, Any?> = mapOf(
        "path" to absolutePath,
        "name" to name,
        "sizeBytes" to length(),
        "createdAtMs" to lastModified(),
        "durationMs" to durationMs,
    )

    companion object {
        const val CHANNEL = "com.toneisle/recorder"
        const val REQ_RECORD_AUDIO = 7101
    }
}
