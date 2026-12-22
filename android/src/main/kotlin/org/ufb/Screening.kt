package org.ufb

import java.nio.charset.CharacterCodingException

/**
 * What a quick local look for private details found. It misses things, so the person still
 * needs to check. An empty result doesn't mean that a report is safe to share.
 *
 * @property findings Kinds of private details by path. The matched text is never included.
 * @property unchecked Paths of files that only a person can check, such as pictures.
 */
data class Screening(val findings: Map<String, List<String>>, val unchecked: List<String>)

private val RULES = mapOf(
    "authorization" to Regex("""(?i)\b(bearer|basic)\s+[\w.+/=-]{6,}"""),
    "credential" to Regex("""(?i)\b(password|token|secret|api[_-]?key)\b["'\s]*[:=]\s*[^\s,}]+"""),
    "email" to Regex("""[\w.+-]{1,128}@[\w.-]{1,255}\.[a-zA-Z]{2,}"""),
    "known-token" to Regex("(gh[pousr]_|github_pat_|sk-)[a-zA-Z0-9_-]{10,}"),
    "private-key" to Regex("-----BEGIN [A-Z ]*PRIVATE KEY-----")
)

/** Look for private details in the message, the fields, the file names and text files up to 1 MiB. */
fun Report.screen(): Screening {
    val findings = sortedMapOf<String, List<String>>()
    val unchecked = mutableListOf<String>()
    fun look(path: String, text: String) {
        val found = RULES.filterValues { it.containsMatchIn(text) }.keys.toList()
        if (found.isNotEmpty()) findings[path] = found
    }
    look(MARKDOWN, (listOf(markdown) + files.keys).joinToString("\n"))
    for ((path, bytes) in files) {
        val text = try {
            if (bytes.size > 1 shl 20 || 0.toByte() in bytes) null
            else bytes.decodeToString(throwOnInvalidSequence = true)
        } catch (_: CharacterCodingException) {
            null
        }
        if (text == null) unchecked.add(path) else look(path, text)
    }
    return Screening(findings, unchecked)
}
