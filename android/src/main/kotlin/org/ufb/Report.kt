package org.ufb

import java.io.IOException
import java.io.OutputStream
import java.security.MessageDigest
import java.text.Normalizer
import java.util.GregorianCalendar
import java.util.Locale
import java.util.UUID
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** Edition of the spec that these reports follow. */
const val EDITION = "2026.12.22"
internal const val MARKDOWN = "feedback.md"

/** A report that breaks the spec or can't be sent to a site. */
class InvalidReport(message: String) : IllegalArgumentException(message)

/**
 * Feedback to save or send, as [the spec](https://ufb.brandonbloom.name/sink.html) describes.
 *
 * Show the message, fields and file paths to the person before sending. Create a new report
 * after an edit. Keep an unchanged one, or its ID, so that sending it can be retried.
 */
class Report private constructor(
    /** What the person wrote, in Markdown. */
    val message: String,
    fields: Map<String, String>,
    files: Map<String, ByteArray>,
    /** Identifies this report, so that sending it twice counts once. */
    val id: UUID,
    follow: Map<String, ByteArray>
) {
    /**
     * Write a report on this device. Nothing is sent.
     *
     * @param message Markdown. Use [place] to show a file between paragraphs.
     * @param fields Details by name, such as subject, app and version. Empty ones are left out.
     * @param files Contents by path. Get the paths of files that the person attached from
     * [attachmentPaths]. A file that answers a named request goes in data, such as
     * data/system.json. Don't change the arrays afterwards.
     */
    @JvmOverloads constructor(
        message: String = "",
        fields: Map<String, String> = emptyMap(),
        files: Map<String, ByteArray> = emptyMap(),
        id: UUID = UUID.randomUUID()
    ) : this(message, fields, files, id, emptyMap())

    /** Details by name. */
    val fields: Map<String, String> = fields.filterValues { it.isNotEmpty() }

    /** Contents by path, such as attachments/Screenshot.png. */
    val files: Map<String, ByteArray> = files.toSortedMap()

    /** The exact feedback.md. */
    val markdown: String

    /** Paths of files that will follow. */
    internal val later: Set<String> = follow.keys.toSet()

    init {
        if (fields.keys.any { it in listOf("ufb", "id", "files") })
            throw InvalidReport("The fields ufb, id and files are filled in for you.")
        val paths = files.keys + follow.keys
        checkPaths(paths)
        if (message.isBlank() && paths.none { it.startsWith("attachments/") || it.startsWith("data/") })
            throw InvalidReport("Add a message or a file.")
        markdown = frontMatter(id, this.fields, follow) + message
    }

    /** Write an unencrypted ZIP and close the output. Save it with a .ufb extension. */
    @Throws(IOException::class)
    fun writeTo(output: OutputStream) {
        ZipOutputStream(output).use { zip ->
            for ((path, bytes) in listOf(MARKDOWN to markdown.encodeToByteArray()) + files.toList()) {
                zip.putNextEntry(ZipEntry(path).apply {
                    method = ZipEntry.STORED
                    size = bytes.size.toLong()
                    compressedSize = size
                    crc = CRC32().apply { update(bytes) }.value
                    time = GregorianCalendar(1980, 0, 2).timeInMillis  // The same report makes the same ZIP.
                })
                zip.write(bytes)
                zip.closeEntry()
            }
        }
    }

    /** Leave every file out and mark it to follow. The result is the same each time. */
    internal fun withoutFiles() = Report(message, fields, emptyMap(), id, files)

    companion object {
        /**
         * Choose where attached files go, in the same order as their names. A name changes only
         * where some system can't store it, or where two are the same.
         */
        @JvmStatic
        fun attachmentPaths(names: List<String>): List<String> {
            val taken = mutableSetOf<String>()
            return names.map { original ->
                var name = safeName(original)
                val (stem, extension) = splitExtension(name)
                var n = 2
                while (!taken.add(fold(name))) {
                    val end = " (${n++})$extension"
                    name = shorten(stem, 255 - end.encodeToByteArray().size) + end
                }
                "attachments/$name"
            }
        }

        /**
         * Return the line that shows a file in the message. Put an empty line before and after it.
         * A picture is recognized by its extension.
         */
        @JvmStatic
        @JvmOverloads
        fun place(path: String, label: String = path.substringAfterLast('/')): String {
            val text = label.replace(Regex("[\\r\\n]+"), " ").replace(Regex("""[\\\[\]]"""), """\\$0""")
            val target = path.replace("%", "%25").replace("#", "%23").replace("&", "%26")
            val picture = path.substringAfterLast('.', "").lowercase(Locale.ROOT) in
                listOf("png", "jpg", "jpeg", "gif", "webp", "heic", "avif", "svg")
            return "${if (picture) "!" else ""}[$text](<$target>)"
        }
    }
}

private val ORDER =
    listOf("time", "subject", "app", "version", "url", "reply", "platform", "os", "browser", "device", "via")

private fun frontMatter(id: UUID, fields: Map<String, String>, later: Map<String, ByteArray>) = buildString {
    append("---\nufb: ${quote(EDITION)}\nid: ${quote(id.toString())}\n")
    val names = fields.keys.sortedWith(compareBy({ ORDER.indexOf(it).let { i -> if (i < 0) ORDER.size else i } }, { it }))
    for (name in names) {
        val key = if (name.matches(Regex("[A-Za-z][A-Za-z0-9_-]*"))) name else quote(name)
        append("$key: ${quote(fields.getValue(name))}\n")
    }
    if (later.isNotEmpty()) append("files:\n")
    for ((path, bytes) in later.toSortedMap()) {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(Locale.ROOT, it) }
        append("  - path: ${quote(path)}\n    later: \"true\"\n    sha256: \"$digest\"\n    size: \"${bytes.size}\"\n")
    }
    append("---\n")
}

/** Write text the way both JSON and YAML read it. */
private fun quote(text: String) = buildString {
    append('"')
    for (char in text) when {
        char == '"' || char == '\\' -> append('\\').append(char)
        char == '\n' -> append("\\n")
        char < ' ' || char in '\u007f'..'\u009f' || char in "\u2028\u2029\ufeff\ufffe\uffff" ->
            append("\\u%04x".format(Locale.ROOT, char.code))
        else -> append(char)
    }
    append('"')
}

private fun safeName(input: String): String {
    var name = input.encodeToByteArray().decodeToString()
        .replace(Regex("""[\u0000-\u001f\u007f-\u009f/\\<>:"|?*]"""), "-").trimStart('.').trimEnd('.', ' ')
    if (name.isEmpty()) name = "file"
    // Windows reserves these names whatever the extension.
    if (name.contains(Regex("""^(con|prn|aux|nul|(com|lpt)[0-9¹²³])(\.|$)""", RegexOption.IGNORE_CASE))) name = "_$name"
    if (name.encodeToByteArray().size > 255) {
        val extension = splitExtension(name).second.takeIf { it.encodeToByteArray().size < 32 } ?: ""
        name = shorten(name.removeSuffix(extension), 255 - extension.encodeToByteArray().size) + extension
    }
    return name.trimEnd('.', ' ')
}

private fun splitExtension(name: String): Pair<String, String> {
    val dot = name.lastIndexOf('.')
    return if (dot > 0) name.take(dot) to name.drop(dot) else name to ""
}

/** Cut text to a number of bytes without splitting a character. */
private fun shorten(text: String, limit: Int): String {
    var end = 0
    var size = 0
    while (end < text.length) {
        val next = end + Character.charCount(text.codePointAt(end))
        size += text.substring(end, next).encodeToByteArray().size
        if (size > limit) break
        end = next
    }
    return text.take(end)
}

/** Two paths with the same folded form can't be stored side by side everywhere. */
private fun fold(path: String) = Normalizer.normalize(path, Normalizer.Form.NFC)
    .lowercase(Locale.ROOT).uppercase(Locale.ROOT).lowercase(Locale.ROOT)

private fun checkPaths(paths: Collection<String>) {
    val seen = mutableSetOf(MARKDOWN)
    for (path in paths) {
        val parts = path.split('/')
        if (path.contains(Regex("""[\u0000-\u001f\u007f\\]""")) || path.encodeToByteArray().decodeToString() != path ||
            parts.any { it in listOf("", ".", "..") || it.encodeToByteArray().size > 255 })
            throw InvalidReport("“$path” isn’t a safe path.")
        if (parts[0] in listOf("attachments", "data") && parts.size != 2)
            throw InvalidReport("“$path” must be directly inside its folder.")
        if (!seen.add(fold(path))) throw InvalidReport("“$path” matches another name.")
    }
    for (path in paths) {
        var folder = fold(path)
        while ('/' in folder) {
            folder = folder.substringBeforeLast('/')
            if (folder in seen) throw InvalidReport("“$path” uses a file as a folder.")
        }
    }
}
