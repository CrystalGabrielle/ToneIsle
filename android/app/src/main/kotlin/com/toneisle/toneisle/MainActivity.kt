package com.toneisle.toneisle

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

import com.toneisle.toneisle.audio.AudioEngineChannel
import com.toneisle.toneisle.audio.EngineEventHub
import com.toneisle.toneisle.audio.RecorderChannel
import com.toneisle.toneisle.audio.SafFileService

/**
 * 音屿 | ToneIsle 主 Activity。
 *
 * 注册四组通道：
 * - com.toneisle/audio    MethodChannel：probe / peaks / play / export / writeBack / restoreBackup
 * - com.toneisle/events   EventChannel：playhead / exportProgress / exportDone / exportError
 * - com.toneisle/files    MethodChannel：SAF 文件选择、创建文档、可用空间、分享
 * - com.toneisle/recorder MethodChannel：内置录音、电平、录音清单与本地产物管理
 * - com.toneisle/gestures MethodChannel：Android 10+ 边缘系统手势排除区
 * 参见 docs/PRD.md §8.3。
 */
class MainActivity : FlutterActivity() {
    private var fileService: SafFileService? = null
    private var engineChannel: AudioEngineChannel? = null
    private var recorderChannel: RecorderChannel? = null
    private var gestureChannel: GestureExclusionChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        EventChannel(messenger, ENGINE_EVENTS).setStreamHandler(EngineEventHub)
        fileService = SafFileService(this)
        // ACTION_SEND 音频分享：临时 URI 权限在本次进程内有效，可直接交给 FFmpeg SAF 读取。
        val shareIntent = intent
        if (shareIntent?.action == Intent.ACTION_SEND &&
            shareIntent.type?.startsWith("audio") == true
        ) {
            @Suppress("DEPRECATION")
            val shared: android.net.Uri? =
                shareIntent.getParcelableExtra<android.net.Uri>(Intent.EXTRA_STREAM)
                    // 部分分享方（含 adb am start --eu）会把 URI 以字符串形式放入 extra。
                    ?: shareIntent.getStringExtra(Intent.EXTRA_STREAM)?.let(android.net.Uri::parse)
            if (shared != null) fileService?.sharedAudioUri = shared.toString()
        }
        engineChannel = AudioEngineChannel(this, messenger)
        recorderChannel = RecorderChannel(this, messenger)
        MethodChannel(messenger, FILE_CHANNEL).setMethodCallHandler(fileService)
        gestureChannel = GestureExclusionChannel(this)
        MethodChannel(messenger, GESTURE_CHANNEL).setMethodCallHandler(gestureChannel)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) gestureChannel?.reapply()
    }

    @Deprecated("SAF 选择使用经典 Activity Result，FlutterActivity 下最稳定")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        fileService?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        recorderChannel?.onRequestPermissionsResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        engineChannel?.release()
        recorderChannel?.release()
        super.onDestroy()
    }

    companion object {
        const val ENGINE_EVENTS = "com.toneisle/events"
        const val FILE_CHANNEL = "com.toneisle/files"
        const val GESTURE_CHANNEL = "com.toneisle/gestures"
    }
}
