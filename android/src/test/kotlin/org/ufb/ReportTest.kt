package org.ufb

import com.google.gson.JsonParser
import java.io.ByteArrayOutputStream
import java.util.UUID
import java.util.zip.ZipInputStream
import org.junit.Assert.*
import org.junit.Test

class ReportTest {
    private val id = UUID.fromString("192e61c0-5fc0-482a-a038-e660781455f2")

    private fun rejects(message: String = "Hi", fields: Map<String, String> = emptyMap(), vararg paths: String) {
        assertThrows(InvalidReport::class.java) { Report(message, fields, paths.associateWith { byteArrayOf() }) }
    }

    @Test fun markdown() {
        val report = Report("Hi\n", mapOf(
            "version" to "2.10", "app" to "no", "subject" to "", "time" to "2026-12-22T09:00:00Z",
            "Board size" to "\"3\"\\\n\u0085\u2028🎧"
        ), id = id)
        assertEquals("""
            ---
            ufb: "2026.12.22"
            id: "192e61c0-5fc0-482a-a038-e660781455f2"
            time: "2026-12-22T09:00:00Z"
            app: "no"
            version: "2.10"
            "Board size": "\"3\"\\\n\u0085\u2028🎧"
            ---
            Hi

        """.trimIndent(), report.markdown)
        assertFalse("subject" in report.fields)
    }

    @Test fun invalidReports() {
        rejects("")
        rejects(" \n", paths = arrayOf("extra/file"))
        rejects(fields = mapOf("id" to "1"))
        for (path in listOf("feedback.md", "/x", "attachments/../x", "attachments/a/b", "a\\b", "a\nb", "a//b", "",
            "data/" + "x".repeat(256))) rejects(paths = arrayOf(path))
        rejects(paths = arrayOf("data/A", "data/a"))
        rejects(paths = arrayOf("extra", "extra/a"))
        Report(files = mapOf("attachments/empty.txt" to byteArrayOf()))
    }

    @Test fun attachmentPaths() {
        assertEquals(listOf(
            "Screenshot 12.png", "screenshot 12 (2).PNG", "a-b-c.txt", "hidden", "_CON.txt", "file", "e\u0301",
            "\u00e9 (2)", "a (2).txt", "a.txt", "A (3).txt", "é".repeat(125) + ".png", "--"
        ).map { "attachments/$it" }, Report.attachmentPaths(listOf(
            "Screenshot 12.png", "screenshot 12.PNG", "a/b:c.txt", "..hidden. ", "CON.txt", "", "e\u0301", "\u00e9",
            "a (2).txt", "a.txt", "A.txt", "é".repeat(200) + ".png", "\r\n"
        )))
    }

    @Test fun place() {
        assertEquals("""![a \[1\] b](<attachments/50%25 %231 (2).PNG>)""",
            Report.place("attachments/50% #1 (2).PNG", "a [1]\r\nb"))
        assertEquals("[clip.mov](<attachments/clip.mov>)", Report.place("attachments/clip.mov"))
    }

    @Test fun archive() {
        val report = Report(files = mapOf("attachments/🎧.txt" to "abc".encodeToByteArray()), id = id)
        fun pack() = ByteArrayOutputStream().also { report.writeTo(it) }.toByteArray()
        assertArrayEquals(pack(), pack())
        val zip = ZipInputStream(pack().inputStream())
        val entries = generateSequence { zip.nextEntry }.map { it.name to zip.readBytes().decodeToString() }.toList()
        assertEquals(listOf("feedback.md" to report.markdown, "attachments/🎧.txt" to "abc"), entries)
    }

    @Test fun withoutFiles() {
        val report = Report(files = mapOf("attachments/a.log" to "abc".encodeToByteArray()), id = id).withoutFiles()
        assertTrue(report.files.isEmpty())
        assertTrue(report.markdown, report.markdown.endsWith("""
            files:
              - path: "attachments/a.log"
                later: "true"
                sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                size: "3"
            ---

        """.trimIndent()))
    }

    @Test fun screening() {
        val result = Report("Mail sam@example.org", files = mapOf(
            "attachments/a.log" to "password=hunter2".encodeToByteArray(),
            "attachments/b.png" to byteArrayOf(0, 1),
            "attachments/c.txt" to "Fine".encodeToByteArray()
        )).screen()
        assertEquals(mapOf("feedback.md" to listOf("email"), "attachments/a.log" to listOf("credential")), result.findings)
        assertEquals(listOf("attachments/b.png"), result.unchecked)
    }

    @Test fun comments() {
        val bytes = FileComment.encode(listOf(
            FileComment("attachments/a.png", "Here", 0.25, 0.5),
            FileComment("attachments/a.mov", "Then", startMs = 0, endMs = 1500)
        ))
        assertEquals(JsonParser.parseString("""{"comments": [
            {"file": "attachments/a.png", "comment": "Here", "region": {"x": 0.25, "y": 0.5}},
            {"file": "attachments/a.mov", "comment": "Then", "time": {"start": "0ms", "end": "1500ms"}}
        ]}"""), JsonParser.parseString(bytes.decodeToString()))
        for (bad in listOf<() -> Unit>(
            { FileComment("a", " ") }, { FileComment("a", "x", 1.0, 0.0) }, { FileComment("a", "x", 0.5) },
            { FileComment("a", "x", Double.NaN, 0.0) }, { FileComment("a", "x", startMs = 5, endMs = 5) },
            { FileComment("a", "x", endMs = 5) }
        )) assertThrows(InvalidReport::class.java) { bad() }
    }
}
