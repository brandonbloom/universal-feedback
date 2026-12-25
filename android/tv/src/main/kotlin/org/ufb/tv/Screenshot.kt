package org.ufb.tv

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import java.io.ByteArrayOutputStream

/** Pictures an app's own window. It can't see other apps, and needs no permission. */
internal object Screenshot {
    private const val WIDTH = 1280
    private const val QUALITY = 80
    private val main = Handler(Looper.getMainLooper())
    private val worker by lazy { Handler(HandlerThread("ufb-screenshot").apply { start() }.looper) }

    /** Call [done] on the main thread with a JPEG, or null if this window can't be copied. */
    fun capture(activity: Activity, done: (ByteArray?) -> Unit) {
        val root = activity.window.decorView
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || root.width == 0 || root.height == 0) return done(null)
        val scale = minOf(1f, WIDTH.toFloat() / root.width)
        val picture = bitmap(root.width * scale, root.height * scale)
        val canvas = Canvas(picture).apply { drawColor(Color.BLACK) }

        fun window() = copy({ to, heard -> PixelCopy.request(activity.window, to, heard, worker) },
            bitmap(root.width * scale, root.height * scale)) { copied ->
            copied?.let { canvas.drawBitmap(it, 0f, 0f, null) }
            val jpeg = copied?.let {
                ByteArrayOutputStream().also { out -> picture.compress(Bitmap.CompressFormat.JPEG, QUALITY, out) }.toByteArray()
            }
            main.post { done(jpeg) }
        }

        // Video plays on a surface of its own, behind a clear hole in the window. Draw it first.
        val video = findVideo(root) ?: return window()
        val at = IntArray(2).also(video::getLocationInWindow)
        val area = Rect((at[0] * scale).toInt(), (at[1] * scale).toInt(),
            ((at[0] + video.width) * scale).toInt(), ((at[1] + video.height) * scale).toInt())
        copy({ to, heard -> PixelCopy.request(video, to, heard, worker) },
            bitmap(area.width().toFloat(), area.height().toFloat())) { frame ->
            frame?.let { canvas.drawBitmap(it, null, area, null) }  // Protected video stays black.
            window()
        }
    }

    private fun copy(
        request: (Bitmap, PixelCopy.OnPixelCopyFinishedListener) -> Unit, to: Bitmap, done: (Bitmap?) -> Unit
    ) = try {
        request(to) { result -> done(to.takeIf { result == PixelCopy.SUCCESS }) }
    } catch (_: IllegalArgumentException) {  // There is no surface to copy yet, or any more.
        done(null)
    }

    private fun bitmap(width: Float, height: Float) =
        Bitmap.createBitmap(maxOf(1, width.toInt()), maxOf(1, height.toInt()), Bitmap.Config.ARGB_8888)

    private fun findVideo(view: View): SurfaceView? = when {
        view.visibility != View.VISIBLE -> null
        view is SurfaceView -> view.takeIf { it.width > 0 && it.height > 0 }
        view is ViewGroup -> (0 until view.childCount).firstNotNullOfOrNull { findVideo(view.getChildAt(it)) }
        else -> null
    }
}
