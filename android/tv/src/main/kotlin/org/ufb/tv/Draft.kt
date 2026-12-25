package org.ufb.tv

import org.ufb.Report

/** What the person has so far. It outlives the screen, so closing feedback never loses words. */
internal class Draft(val fields: Map<String, String>, val screenshot: ByteArray?, private val included: Boolean) {
    var message = ""
        set(value) {
            if (value != field) built = null
            field = value
        }

    var includesScreenshot = included && screenshot != null
        set(value) {
            if (value != field) built = null
            field = value && screenshot != null
        }

    val isReady get() = message.isNotBlank() || includesScreenshot

    /** Whether closing keeps it. A picture that was there from the start is nobody's work until it's sent. */
    val isWorthKeeping get() = message.isNotBlank() || includesScreenshot && (!included || built != null)

    private var built: Report? = null

    /** The same report until something changes, so that a retry can't count twice. */
    fun report(): Report = built ?: Report(
        message.trim(), fields, if (includesScreenshot) mapOf(PATH to screenshot!!) else emptyMap()
    ).also { built = it }

    companion object {
        val PATH = Report.attachmentPaths(listOf("Screenshot.jpg")).single()
    }
}
