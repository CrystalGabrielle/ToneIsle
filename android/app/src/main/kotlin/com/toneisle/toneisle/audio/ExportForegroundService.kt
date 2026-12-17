package com.toneisle.toneisle.audio

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import com.toneisle.toneisle.R

/**
 * 导出前台服务与进度通知（PRD §5.6 / §7.3）。
 * Activity 被销毁时导出任务仍在引擎线程继续；服务只负责保活与通知，
 * 任何通知/服务异常都不影响导出主链路。
 */
class ExportForegroundService : Service() {
    override fun onCreate() {
        super.onCreate()
        try {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, "音频导出", NotificationManager.IMPORTANCE_LOW).apply {
                        description = "导出进度与完成状态"
                    },
                )
            }
            val notification = notification(0, "正在准备导出…")
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: Exception) {
            stopSelf()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_PROGRESS -> {
                val value = intent.getIntExtra(EXTRA_PROGRESS, 0).coerceIn(0, 100)
                try {
                    val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    manager.notify(NOTIFICATION_ID, notification(value, "正在导出 $value%"))
                } catch (_: Exception) {
                }
            }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun notification(progress: Int, text: String): Notification =
        Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("音屿 · 音频导出")
            .setContentText(text)
            .setProgress(100, progress, progress <= 0)
            .setOngoing(true)
            .build()

    companion object {
        const val CHANNEL_ID = "toneisle_export"
        const val NOTIFICATION_ID = 7301
        const val ACTION_START = "com.toneisle.export.START"
        const val ACTION_PROGRESS = "com.toneisle.export.PROGRESS"
        const val ACTION_STOP = "com.toneisle.export.STOP"
        const val EXTRA_PROGRESS = "progress"

        fun start(context: Context) {
            try {
                context.startForegroundService(
                    Intent(context, ExportForegroundService::class.java).setAction(ACTION_START),
                )
            } catch (_: Exception) {
                // 后台启动受限时降级为无通知导出。
            }
        }

        fun progress(context: Context, value: Int) {
            try {
                context.startService(
                    Intent(context, ExportForegroundService::class.java)
                        .setAction(ACTION_PROGRESS)
                        .putExtra(EXTRA_PROGRESS, value),
                )
            } catch (_: Exception) {
            }
        }

        fun stop(context: Context) {
            try {
                context.startService(
                    Intent(context, ExportForegroundService::class.java).setAction(ACTION_STOP),
                )
            } catch (_: Exception) {
            }
        }
    }
}
