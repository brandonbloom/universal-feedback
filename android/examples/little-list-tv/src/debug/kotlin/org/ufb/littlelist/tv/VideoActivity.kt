package org.ufb.littlelist.tv
import android.app.Activity
import android.graphics.*
import android.os.Bundle
import android.view.*
import android.widget.*
import org.ufb.tv.TvFeedback
class VideoActivity : Activity(), SurfaceHolder.Callback {
    private val f by lazy { TvFeedback(this) { throw java.io.IOException() }.apply { includesScreenshot = true } }
    override fun onCreate(s: Bundle?) { super.onCreate(s)
        setContentView(FrameLayout(this).apply {
            addView(SurfaceView(context).also { it.holder.addCallback(this@VideoActivity) })
            addView(TextView(context).apply { text = "12:34 HUD over video"; textSize = 32f; setPadding(90, 60, 0, 0) }) }) }
    override fun surfaceCreated(h: SurfaceHolder) { val c = h.lockCanvas(); c.drawColor(Color.rgb(20, 90, 60)); c.drawCircle(960f, 540f, 300f, Paint().apply { color = Color.YELLOW }); h.unlockCanvasAndPost(c) }
    override fun surfaceChanged(h: SurfaceHolder, a: Int, b: Int, c: Int) = Unit
    override fun surfaceDestroyed(h: SurfaceHolder) = Unit
    override fun onKeyDown(k: Int, e: KeyEvent): Boolean { if (k == KeyEvent.KEYCODE_MEDIA_RECORD) f.open(); return super.onKeyDown(k, e) }
}
