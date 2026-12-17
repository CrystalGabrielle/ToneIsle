package com.toneisle.toneisle.audio

import android.app.Activity
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** com.toneisle/audio 通道分发（PRD §8.3）。所有耗时操作切到引擎单线程。 */
class AudioEngineChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val files = SafFileService(activity)
    private val probe = AudioProbe(activity, files, executor)
    private val player = AudioPlayer(activity)
    private val exporter = ExportRenderer(activity, files, executor)

    init {
        channel.setMethodCallHandler { call, result -> onCall(call, result) }
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> probe.probe(call.argument<String>("uri") ?: "") { data, error ->
                reply(result, data, error)
            }
            "peaks" -> probe.peaks(
                call.argument<String>("uri") ?: "",
                call.argument<Int>("bucketCount") ?: 600,
                (call.argument<Number>("startMs") ?: 0).toLong(),
                (call.argument<Number>("endMs") ?: 0).toLong(),
            ) { data, error -> reply(result, data, error) }
            "play" -> {
                player.play(
                    call.argument<String>("uri") ?: "",
                    call.argument<Int>("startMs") ?: 0,
                    call.argument<Int>("endMs") ?: 0,
                    call.argument<Double>("rate") ?: 1.0,
                    call.argument<Boolean>("abLoop") ?: false,
                )
                result.success(null)
            }
            "pause" -> {
                player.pause()
                result.success(null)
            }
            "seek" -> {
                player.seek(call.argument<Int>("ms") ?: 0)
                result.success(null)
            }
            "export" -> {
                val spec = call.arguments as? Map<*, *>
                if (spec == null) {
                    result.error(EngineErrors.E_UNKNOWN, "导出参数缺失", null)
                    return
                }
                val taskId = "task_${System.currentTimeMillis()}"
                exporter.export(spec) { _, _ ->
                    // 完成/失败通过 com.toneisle/events 推送，避免长任务占用 MethodChannel result。
                }
                result.success(taskId)
            }
            "mixPreview" -> {
                val spec = call.arguments as? Map<*, *>
                if (spec == null) {
                    result.error(EngineErrors.E_UNKNOWN, "混音参数缺失", null)
                    return
                }
                exporter.preview(spec) { path, error -> reply(result, path, error) }
            }
            "cancel" -> {
                exporter.cancel(call.argument<String>("taskId") ?: "")
                result.success(null)
            }
            "writeBack" -> {
                executor.execute {
                    val ok = exporter.writeBack(
                        call.argument<String>("targetUri") ?: "",
                        call.argument<String>("tempPath") ?: "",
                        call.argument<Boolean>("overwrite") ?: false,
                    )
                    reply(result, ok, if (ok) null else EngineErrors.E_URI_PERMISSION)
                }
            }
            "restoreBackup" -> {
                executor.execute {
                    val ok = exporter.restoreBackup(call.argument<String>("projectId") ?: "")
                    reply(result, ok, if (ok) null else EngineErrors.E_URI_PERMISSION)
                }
            }
            "freeBytes" -> result.success(files.freeBytes())
            else -> result.notImplemented()
        }
    }

    private fun reply(result: MethodChannel.Result, data: Any?, error: String?) {
        main.post {
            try {
                if (error != null) result.error(error, error, null) else result.success(data)
            } catch (_: Exception) {
                // 页面已销毁时忽略结果。
            }
        }
    }

    fun release() {
        player.release()
        exporter.releasePreview()
        executor.shutdownNow()
    }

    companion object {
        const val CHANNEL = "com.toneisle/audio"
    }
}
