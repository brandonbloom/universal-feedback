package org.ufb.tv

import android.app.AlertDialog
import android.app.Dialog
import android.content.Context
import android.graphics.BitmapFactory
import android.os.Bundle
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.ImageView
import android.widget.TextView

/**
 * The screen itself. It sits at the top, above where a TV keyboard comes up, so nothing moves
 * when the keyboard does.
 */
internal class FeedbackScreen(context: Context, private val draft: Draft, private val send: (Draft) -> Unit) :
    Dialog(context, R.style.ufb_tv_screen) {
    private val message by lazy { findViewById<EditText>(R.id.ufb_tv_message) }
    private val button by lazy { findViewById<Button>(R.id.ufb_tv_send) }
    private val problem by lazy { findViewById<TextView>(R.id.ufb_tv_problem) }
    private val picture by lazy { findViewById<View>(R.id.ufb_tv_picture) }
    private var wantsKeyboard = true

    var isSending = false
        set(value) {
            field = value
            message.isEnabled = !value
            picture.isEnabled = !value
            if (value) fail(null, canRetry = false)
            update()
        }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(R.layout.ufb_tv_feedback)
        window!!.apply {
            setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            setGravity(Gravity.TOP)
            setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        }

        message.setText(draft.message)
        message.setSelection(message.length())
        // Without the multi-line type the keyboard has a Send key. The text still wraps.
        message.setRawInputType(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or
            InputType.TYPE_TEXT_FLAG_AUTO_CORRECT)
        message.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(s: Editable) {
                draft.message = s.toString()
                fail(null, canRetry = false)
            }
        })
        message.setOnEditorActionListener { _, action, _ ->
            if (action == EditorInfo.IME_ACTION_SEND && draft.isReady) {
                hideKeyboard()
                send(draft)
            }
            true
        }
        button.setOnClickListener { send(draft) }

        findViewById<Button>(R.id.ufb_tv_details).apply {
            if (draft.details.isEmpty()) visibility = View.GONE
            setOnClickListener {
                AlertDialog.Builder(context, android.R.style.Theme_Material_Dialog_Alert)
                    .setTitle(R.string.ufb_tv_details)
                    .setMessage(draft.details)
                    .setPositiveButton(android.R.string.ok, null)
                    .show()
            }
        }

        val screenshot = draft.screenshot
        if (screenshot == null) picture.visibility = View.GONE else {
            findViewById<ImageView>(R.id.ufb_tv_image)
                .setImageBitmap(BitmapFactory.decodeByteArray(screenshot, 0, screenshot.size))
            picture.setOnClickListener {
                draft.includesScreenshot = !draft.includesScreenshot
                fail(null, canRetry = false)
            }
        }
        update()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || !wantsKeyboard || isSending) return
        wantsKeyboard = false
        message.requestFocus()
        message.post { keyboard.showSoftInput(message, 0) }
    }

    /** Show what went wrong beside the button that fixes it, or clear it. */
    fun fail(text: String?, canRetry: Boolean) {
        problem.text = text
        button.setText(if (canRetry) R.string.ufb_tv_retry else R.string.ufb_tv_send)
        update()
        if (canRetry) button.requestFocus()
    }

    private fun update() {
        button.isEnabled = draft.isReady && !isSending
        if (isSending) button.setText(R.string.ufb_tv_sending)
        val included = draft.includesScreenshot
        findViewById<ImageView>(R.id.ufb_tv_image).imageAlpha = if (included) 255 else 100
        findViewById<TextView>(R.id.ufb_tv_picture_label).apply {
            setText(if (included) R.string.ufb_tv_remove_screenshot else R.string.ufb_tv_add_screenshot)
            setCompoundDrawablesRelativeWithIntrinsicBounds(
                if (included) R.drawable.ufb_tv_remove else R.drawable.ufb_tv_add, 0, 0, 0)
        }
    }

    private fun hideKeyboard() {
        keyboard.hideSoftInputFromWindow(message.windowToken, 0)
    }

    private val keyboard get() = context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
}
