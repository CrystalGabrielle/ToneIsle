package com.toneisle.toneisle

import android.app.Activity
import android.graphics.Rect
import android.os.Build
import android.view.View
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 全面屏手势排除区（Android 10 / API 29+）。
 *
 * 系统返回手势从屏幕左右边缘触发，而单轨双滑轴与多轨时间轴的选区工具必须能在边缘附近
 * 横向拖动。Flutter 侧把可交互区域的窗口坐标以逻辑像素传入，这里换算成物理像素后调用
 * [View.setSystemGestureExclusionRects]，让该竖向带上的边缘滑动交给应用处理。
 *
 * 系统对每条边缘的排除高度有 200dp 上限（其余仍留给系统手势），因此 Dart 侧会先把
 * 区域收敛到 200dp 以内再下发；这里只做密度换算与生命周期内的重新应用。
 */
class GestureExclusionChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private var rects: List<Rect> = emptyList()

    init {
        // 旋转、分屏、键盘弹出等都会改变窗口尺寸，布局变化后重新下发。
        activity.window.decorView.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> reapply() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setExclusionRects" -> {
                rects = parse(call.argument<Any?>("rects"))
                reapply()
                result.success(rects.size)
            }
            "clearExclusionRects" -> {
                rects = emptyList()
                reapply()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** 窗口重新获得焦点时（例如从 SAF 文件选择器返回）重新应用，避免被系统重置。 */
    fun reapply() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val decor: View = activity.window.decorView
        decor.post {
            try {
                @Suppress("NewApi")
                decor.setSystemGestureExclusionRects(rects)
            } catch (ignored: Throwable) {
                // 部分 OEM 定制 SystemUI 可能拒绝排除区；不影响应用本身交互。
            }
        }
    }

    /** 入参为 List<Map>{left,top,right,bottom}，单位逻辑像素。 */
    private fun parse(raw: Any?): List<Rect> {
        val list = raw as? List<*> ?: return emptyList()
        val density = activity.resources.displayMetrics.density
        return list.mapNotNull { item ->
            val map = item as? Map<*, *> ?: return@mapNotNull null
            val left = (map["left"] as? Number)?.toFloat() ?: return@mapNotNull null
            val top = (map["top"] as? Number)?.toFloat() ?: return@mapNotNull null
            val right = (map["right"] as? Number)?.toFloat() ?: return@mapNotNull null
            val bottom = (map["bottom"] as? Number)?.toFloat() ?: return@mapNotNull null
            if (right <= left || bottom <= top) return@mapNotNull null
            Rect(
                (left * density).toInt(),
                (top * density).toInt(),
                (right * density).toInt(),
                (bottom * density).toInt(),
            )
        }
    }
}
