package com.toneisle.toneisle.audio

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/** 原生 → Dart 的事件总线（进度、播放头、完成、错误）。始终切回主线程发送。 */
object EngineEventHub : EventChannel.StreamHandler {
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var sink: EventChannel.EventSink? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun emit(type: String, payload: Map<String, Any?> = emptyMap()) {
        val data: MutableMap<String, Any?> = mutableMapOf("type" to type)
        data.putAll(payload)
        mainHandler.post {
            try {
                sink?.success(data)
            } catch (_: Exception) {
                // Activity 销毁后事件丢弃，不影响引擎线程。
            }
        }
    }
}
