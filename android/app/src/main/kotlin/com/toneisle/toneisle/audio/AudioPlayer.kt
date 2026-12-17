package com.toneisle.toneisle.audio

import android.content.Context
import android.media.MediaPlayer
import android.net.Uri
import android.os.Handler
import android.os.Looper

/** 播放与选区试听（PRD §5.5）：系统 MediaPlayer + 100ms 播放头事件。 */
class AudioPlayer(private val context: Context) {
    private val handler = Handler(Looper.getMainLooper())
    private var player: MediaPlayer? = null
    private var startMs = 0
    private var endMs = 0
    private var loop = false
    private var rate = 1.0f

    private val ticker = object : Runnable {
        override fun run() {
            val p = player ?: return
            if (!p.isPlaying) return
            val position = p.currentPosition
            EngineEventHub.emit("playhead", mapOf("playheadMs" to position))
            if (endMs > 0 && position >= endMs) {
                if (loop) {
                    p.seekTo(startMs)
                } else {
                    p.pause()
                    EngineEventHub.emit("playhead", mapOf("playheadMs" to endMs))
                    return
                }
            }
            handler.postDelayed(this, 100)
        }
    }

    fun play(uriString: String, start: Int, end: Int, speed: Double, abLoop: Boolean) {
        try {
            release()
            startMs = start
            endMs = end
            loop = abLoop
            rate = speed.toFloat().coerceIn(0.5f, 2.0f)
            val p = MediaPlayer()
            if (AudioPaths.isLocal(uriString)) {
                p.setDataSource(AudioPaths.fileOf(uriString).absolutePath)
            } else {
                p.setDataSource(context, Uri.parse(uriString))
            }
            p.setOnPreparedListener {
                try {
                    it.playbackParams = it.playbackParams.setSpeed(rate)
                } catch (_: Exception) {
                    // 部分机型不支持变速，忽略后按 1.0× 播放。
                }
                it.seekTo(startMs)
                it.start()
                handler.post(ticker)
            }
            p.setOnCompletionListener {
                EngineEventHub.emit("playhead", mapOf("playheadMs" to endMs))
            }
            p.setOnErrorListener { _, _, _ ->
                release()
                true
            }
            p.prepareAsync()
            player = p
        } catch (_: Exception) {
            release()
        }
    }

    fun pause() {
        try {
            player?.takeIf { it.isPlaying }?.pause()
        } catch (_: Exception) {
        }
        handler.removeCallbacks(ticker)
    }

    fun seek(ms: Int) {
        try {
            player?.seekTo(ms)
        } catch (_: Exception) {
        }
    }

    fun release() {
        handler.removeCallbacks(ticker)
        try {
            player?.release()
        } catch (_: Exception) {
        }
        player = null
    }
}
