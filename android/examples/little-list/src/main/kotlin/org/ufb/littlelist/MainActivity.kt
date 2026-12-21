package org.ufb.littlelist

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.widget.*
import kotlin.concurrent.thread
import org.ufb.Draft

class MainActivity : Activity() {
    private lateinit var task: CheckBox
    private lateinit var note: EditText
    private lateinit var include: CheckBox
    private lateinit var save: Button

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        task = CheckBox(this).apply { id = 1; text = "Water the plants" }
        note = EditText(this).apply {
            id = 2
            hint = "Feedback"
            setText("Can I repeat this task every week?")
        }
        include = CheckBox(this).apply { id = 3; text = "Include task status" }
        save = Button(this).apply {
            text = "Save bundle"
            setOnClickListener {
                if (note.text.isBlank()) {
                    note.error = "Write a note"
                    return@setOnClickListener
                }
                startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_TITLE, "little-list.ufb")
                }, 1)
            }
        }
        val form = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            val margin = (20 * resources.displayMetrics.density).toInt()
            setPadding(margin, margin, margin, margin)
            addView(task)
            addView(note)
            addView(include)
            addView(save)
        }
        setContentView(ScrollView(this).apply {
            fitsSystemWindows = true
            addView(form)
        })
    }

    override fun onActivityResult(request: Int, result: Int, data: Intent?) {
        super.onActivityResult(request, result, data)
        if (request != 1 || result != RESULT_OK) return
        val destination = data?.data ?: return
        val draft = Draft(note.text.toString()).apply {
            app = "Little List"
            reportingApp = app
            reportingAppVersion = "1.0"
        }
        val status = if (include.isChecked) "completed=${task.isChecked}\n" else null
        save.isEnabled = false
        thread {
            val message = try {
                status?.let { draft.attach("status.txt", "text/plain", it.toByteArray()) }
                val report = draft.review()
                report.writeTo(checkNotNull(contentResolver.openOutputStream(destination)))
                "Bundle saved"
            } catch (error: Exception) {
                "Couldn’t save bundle"
            }
            runOnUiThread {
                save.isEnabled = true
                Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
            }
        }
    }
}
