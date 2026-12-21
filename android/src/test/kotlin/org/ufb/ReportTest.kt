package org.ufb

import java.io.IOException
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ReportTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun offline() {
        val draft = Draft()
        val bytes = "password=demo".toByteArray()
        val id = draft.attach("../😃", "text/plain", bytes)
        draft.attach("picture", "image/png", byteArrayOf(1))
        draft.app = "test@example.org"
        val report = draft.review()
        bytes.fill(0)
        draft.remove(id)
        draft.app = null
        assertNotEquals(report.id, draft.review().id)
        val file = tmp.newFile()
        report.writeTo(file.outputStream())
        val copy = Report.read(file)
        assertEquals(report.manifest, copy.manifest)
        assertEquals("password=demo", copy.open(id).reader().readText())
        assertEquals(listOf("email"), copy.privacy()[0].flags)
        assertEquals(listOf("credential"), copy.privacy()[1].flags)
        assertEquals("unchecked", copy.privacy()[2].status)

        val damaged = tmp.newFile()
        ZipFile(file).use { zip ->
            ZipOutputStream(damaged.outputStream()).use { out ->
                for (entry in zip.entries()) {
                    val contents = zip.getInputStream(entry).readBytes()
                    if (entry.name == "artifacts/$id") contents.fill(0)
                    entry.crc = java.util.zip.CRC32().apply { update(contents) }.value
                    out.putNextEntry(entry)
                    out.write(contents)
                    out.closeEntry()
                }
            }
        }
        assertThrows(IOException::class.java) { Report.read(damaged) }
    }

    @Test fun invalidInputs() {
        assertThrows(IllegalArgumentException::class.java) { Draft().review() }
        assertThrows(IllegalArgumentException::class.java) { Draft(" ").review() }
        assertThrows(IllegalArgumentException::class.java) { Draft().attach("x","text/plain",byteArrayOf()) }
        assertThrows(IllegalArgumentException::class.java) { parse("""{"a":1,"a":2}""") }
        for (origin in listOf("http://example.org", "https://example.org/path", "https://u@example.org")) {
            assertThrows(IllegalArgumentException::class.java) { Client(origin) }
        }
    }

    @Test fun badReceipts() {
        val report = Draft("Synthetic").review()
        for (json in listOf(
            """{"id":"${report.id}","received":"2026-02-31T00:00:00Z"}""",
            """{"id":"${java.util.UUID.randomUUID()}","received":"2026-02-01T00:00:00Z"}"""
        )) {
            val client = Client { _,_,_,_ -> Response(200, json.toByteArray()) }
            assertThrows(IOException::class.java) { client.submit(report) }
        }
    }

    @Test fun resumeValidatesEveryStep() {
        val draft = Draft()
        val id = draft.attach("a","text/plain","abcdef".toByteArray())
        val report = draft.review()
        var offset = 9
        var puts = 0
        val client = Client { method, path, type, body ->
            val json = if (method == "GET") {
                """{"id":"${report.id}","received":"2026-12-20T00:00:00Z","manifest":${report.manifest},
                    "notes":[],"transfers":[{"id":"$id","offset":$offset,"complete":false}]}"""
            } else {
                assertEquals("PUT", method)
                assertEquals("application/octet-stream", type)
                assertTrue(path.endsWith("/$id?offset=2"))
                assertEquals("cd", body!!.decodeToString())
                puts++
                """{"id":"$id","offset":4,"complete":true}"""
            }
            Response(200, json.toByteArray())
        }
        assertThrows(IOException::class.java) { client.resume(report, 2) }
        assertEquals(0, puts)
        offset = 2
        assertThrows(IOException::class.java) { client.resume(report, 2) }
        assertEquals(1, puts)
    }
}
