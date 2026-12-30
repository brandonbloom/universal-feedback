package org.ufb.littlelist.tv

import android.app.Activity
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import android.view.View
import android.widget.ArrayAdapter
import android.widget.ListView
import org.ufb.Client
import org.ufb.Destination
import org.ufb.tv.TvFeedback

class MainActivity : Activity() {
    // `ufb-server sink` on your computer, after `adb reverse tcp:8788 tcp:8788`.
    private val receiver = Destination("http://127.0.0.1:8788/feedback")

    private val feedback by lazy {
        TvFeedback(this) { report -> Client().send(report, receiver) }.apply {
            fields = {
                mapOf("app" to getString(R.string.name), "version" to "1.0", "os" to "Android ${Build.VERSION.RELEASE}")
            }
        }
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(R.layout.main)
        findViewById<ListView>(R.id.tasks).apply {
            adapter = ArrayAdapter(this@MainActivity, android.R.layout.simple_list_item_multiple_choice,
                resources.getStringArray(R.array.tasks))
            requestFocus()
        }
        findViewById<View>(R.id.feedback).setOnClickListener { feedback.open() }
    }

    // A remote with a key to spare can open feedback from anywhere in the app.
    override fun onKeyDown(code: Int, event: KeyEvent): Boolean {
        if (code != KeyEvent.KEYCODE_MEDIA_RECORD) return super.onKeyDown(code, event)
        if (event.repeatCount == 0) feedback.open()
        return true
    }

    override fun onDestroy() {
        feedback.close()
        super.onDestroy()
    }
}
