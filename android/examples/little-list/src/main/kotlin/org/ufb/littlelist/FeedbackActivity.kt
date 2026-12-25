package org.ufb.littlelist

import android.app.Activity
import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import android.text.Editable
import android.text.TextWatcher
import android.text.format.Formatter
import android.view.Menu
import android.view.MenuItem
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.TextView
import android.widget.Toast
import kotlin.concurrent.thread
import org.ufb.Report

/** Writes a report and saves a copy. Closing it keeps the words for next time. */
class FeedbackActivity : Activity() {
    private enum class Choice { UNDECIDED, INCLUDED, DISMISSED }

    private val draft by lazy { getSharedPreferences("feedback", Context.MODE_PRIVATE) }
    private val status by lazy { intent.getStringExtra(STATUS).orEmpty() }
    private var choice = Choice.UNDECIDED
    private var saved = false
    private lateinit var message: EditText
    private var save: Button? = null
    private lateinit var error: TextView

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        open = this
        actionBar?.apply {
            setDisplayHomeAsUpEnabled(true)
            setHomeAsUpIndicator(R.drawable.close)
            setHomeActionContentDescription(R.string.close)
        }
        setContentView(R.layout.feedback)
        message = findViewById(R.id.message)
        error = findViewById(R.id.error)

        if (state == null) message.append(draft.getString(MESSAGE, ""))
        choice = Choice.valueOf(state?.getString(CHOICE) ?: Choice.UNDECIDED.name)
        message.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(text: CharSequence, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(text: CharSequence, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(text: Editable) = show()
        })
        findViewById<View>(R.id.include).setOnClickListener { choose(Choice.INCLUDED) }
        findViewById<View>(R.id.leave_out).setOnClickListener {
            choose(if (choice == Choice.INCLUDED) Choice.UNDECIDED else Choice.DISMISSED)
        }
        findViewById<View>(R.id.status).setOnClickListener {
            AlertDialog.Builder(this).setTitle(findViewById<TextView>(R.id.name).text).setMessage(status.trimEnd())
                .setPositiveButton(R.string.close, null).show()
        }
        show()
        message.requestFocus()
        if (state == null) window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
            WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE)
    }

    override fun onSaveInstanceState(state: Bundle) {
        super.onSaveInstanceState(state)
        state.putString(CHOICE, choice.name)
    }

    override fun onStop() {
        if (!saved) draft.edit().putString(MESSAGE, message.text.toString()).apply()
        super.onStop()
    }

    override fun onDestroy() {
        if (open === this) open = null
        super.onDestroy()
    }

    override fun onCreateOptionsMenu(menu: Menu): Boolean {
        menuInflater.inflate(R.menu.feedback, menu)
        save = menu.findItem(R.id.save_item).actionView?.findViewById<Button>(R.id.save)?.apply {
            setOnClickListener { save() }
        }
        show()
        return true
    }

    override fun onOptionsItemSelected(item: MenuItem): Boolean {
        if (item.itemId != android.R.id.home) return super.onOptionsItemSelected(item)
        finish()
        return true
    }

    private fun save() {
        error.visibility = View.GONE
        val create = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, "little-list.ufb")
        }
        try {
            startActivityForResult(create, SAVE)
        } catch (_: ActivityNotFoundException) {
            // Some TVs have nowhere to save.
            error.visibility = View.VISIBLE
        }
    }

    private fun choose(next: Choice) {
        choice = next
        show()
    }

    private fun show() {
        val included = choice == Choice.INCLUDED
        val name = findViewById<TextView>(R.id.name)
        val detail = findViewById<TextView>(R.id.detail)
        findViewById<View>(R.id.evidence).apply {
            visibility = if (choice == Choice.DISMISSED) View.GONE else View.VISIBLE
            background = if (included) null else getDrawable(R.drawable.suggestion)?.apply { alpha = 80 }
        }
        findViewById<TextView>(R.id.heading).setText(if (included) R.string.files else R.string.suggested)
        findViewById<View>(R.id.include).visibility = if (included) View.GONE else View.VISIBLE
        findViewById<View>(R.id.leave_out).contentDescription =
            getString(if (included) R.string.remove_status else R.string.dismiss_status)
        if (included) {
            name.text = FILE
            detail.text = Formatter.formatShortFileSize(this, status.encodeToByteArray().size.toLong())
        } else {
            name.setText(R.string.status)
            detail.setText(R.string.status_detail)
        }
        save?.isEnabled = !saving && (included || message.text.isNotBlank())
        message.isEnabled = !saving
    }

    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        super.onActivityResult(request, result, data)
        val destination = data?.data
        if (request != SAVE || result != RESULT_OK || destination == null) return
        val files = if (choice != Choice.INCLUDED) emptyMap() else
            mapOf(Report.attachmentPaths(listOf(FILE)).single() to status.encodeToByteArray())
        val report = Report(message.text.toString(), mapOf("app" to "Little List", "version" to "1.0"), files)
        saving = true
        show()
        val app = applicationContext
        thread {
            val stored = write(app, report, destination)
            runOnUiThread { finished(app, stored) }
        }
    }

    companion object {
        const val STATUS = "status"
        private const val MESSAGE = "message"
        private const val CHOICE = "choice"
        private const val FILE = "status.txt"
        private const val SAVE = 1

        // Turning the phone replaces the activity while a copy is being saved.
        private var open: FeedbackActivity? = null
        private var saving = false

        private fun write(app: Context, report: Report, destination: Uri) = try {
            report.writeTo(checkNotNull(app.contentResolver.openOutputStream(destination)))
            true
        } catch (_: Exception) {
            // Don’t leave an empty file behind.
            try { DocumentsContract.deleteDocument(app.contentResolver, destination) } catch (_: Exception) { }
            false
        }

        private fun finished(app: Context, stored: Boolean) {
            saving = false
            if (stored) {
                app.getSharedPreferences("feedback", Context.MODE_PRIVATE).edit().clear().apply()
                Toast.makeText(app, R.string.saved, Toast.LENGTH_SHORT).show()
            }
            open?.apply {
                saved = stored
                if (stored) finish() else {
                    show()
                    error.visibility = View.VISIBLE
                }
            }
        }
    }
}
