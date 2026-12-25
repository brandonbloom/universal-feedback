package org.ufb.tv

import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import java.io.IOException
import org.ufb.Delivery
import org.ufb.InvalidReport
import org.ufb.Report

/** Delivers a report that the person sent. */
fun interface Sender {
    /** This runs on a worker thread. Throw [IOException] if the report may not have arrived. */
    @Throws(IOException::class)
    fun send(report: Report): Delivery
}

/**
 * A feedback screen for Android TV. It opens over the top of the app with the keyboard up, so that
 * someone can speak or type, and works with a remote alone.
 *
 * Keep one for as long as its activity. It holds the draft, so closing the screen keeps the words.
 * Call everything on the main thread.
 *
 * @param sender Where reports go. The app decides, so the screen shows no address.
 */
class TvFeedback(private val activity: Activity, private val sender: Sender) {
    /** Details to send along, such as app and version. The screen lists them under Details. Asked for each new draft. */
    var fields: () -> Map<String, String> = { emptyMap() }

    /**
     * Whether a new draft starts with the picture of the app included. The person can remove it.
     * Turn it off if the app shows private things, and the picture is only suggested.
     */
    var includesScreenshot = true

    /** Called when the screen closes, sent or not. Resume playback here. */
    var onClose: Runnable? = null

    private var draft: Draft? = null
    private var screen: FeedbackScreen? = null
    private var opening = false
    private var sending = false
    private val main = Handler(Looper.getMainLooper())

    /** Whether feedback is on the screen, or about to be. */
    val isOpen get() = opening || screen != null

    /** Picture the app, then open feedback over it. Does nothing if it's open. */
    fun open() {
        if (isOpen) return
        draft?.let { return show(it) }
        opening = true
        val details = fields()
        Screenshot.capture(activity) { picture ->
            opening = false
            if (!activity.isFinishing && !activity.isDestroyed) show(details, picture)
        }
    }

    /**
     * Open feedback with a picture that the app already has, such as one from a player that has
     * since closed. An unsent draft keeps its own picture. Does nothing if feedback is open.
     *
     * @param screenshot A JPEG, or null for none.
     */
    fun open(screenshot: ByteArray?) {
        if (isOpen) return
        draft?.let { return show(it) }
        show(fields(), screenshot)
    }

    private fun show(details: Map<String, String>, picture: ByteArray?) =
        show(Draft(details, picture, includesScreenshot).also { draft = it })

    /** Close the screen and keep the draft. Call this from the activity's onDestroy. */
    fun close() {
        screen?.dismiss()
    }

    private fun show(draft: Draft) {
        screen = FeedbackScreen(activity, draft, ::send).apply {
            setOnDismissListener {
                screen = null
                if (!draft.isWorthKeeping && !sending) this@TvFeedback.draft = null
                onClose?.run()
            }
            show()
            isSending = sending
        }
    }

    private fun send(sent: Draft) {
        if (sending || !sent.isReady) return
        sending = true
        screen?.isSending = true
        val report = sent.report()
        Thread({
            val result = runCatching {
                sender.send(report).also { if (it.missing.isNotEmpty()) throw IOException("Files are missing.") }
            }
            main.post { finish(result) }
        }, "ufb-send").start()
    }

    private fun finish(result: Result<Delivery>) {
        sending = false
        screen?.isSending = false
        result.onSuccess {
            draft = null
            val name = activity.getString(R.string.ufb_tv_feedback)
            val ref = it.ref?.let { ref -> if (ref.startsWith("#")) "$name $ref" else ref } ?: name
            val text = activity.getString(R.string.ufb_tv_sent, ref)
            Toast.makeText(activity.applicationContext, text, Toast.LENGTH_LONG).show()
            screen?.dismiss()
        }.onFailure {
            when (it) {
                is IOException -> screen?.fail(activity.getString(R.string.ufb_tv_failed), canRetry = true)
                is InvalidReport -> screen?.fail(it.message, canRetry = false)
                else -> throw it
            }
        }
    }
}
