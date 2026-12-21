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

    @Test fun reportingApp() {
        val draft = Draft("Sample")
        draft.app = "Player"
        draft.reportingApp = "test@example.org"
        draft.reportingAppVersion = "1.2"
        val report = draft.review()
        val file = tmp.newFile()
        report.writeTo(file.outputStream())
        val copy = Report.read(file)
        assertEquals("Player", copy.app)
        assertEquals("test@example.org", copy.reportingApp)
        assertEquals("1.2", copy.reportingAppVersion)
        assertEquals(listOf("email"), copy.privacy().first().flags)
        val remote = parse(copy.manifest).asJsonObject
        assertTrue(report.matches(remote))
        remote.addProperty("reportingAppVersion", "1.3")
        assertFalse(report.matches(remote))
        val limit = "🎧".repeat(120)
        draft.reportingApp = limit
        draft.reportingAppVersion = limit
        assertEquals(limit, draft.review().reportingApp)
        for (bad in listOf(null, "", " ", "x\ny", "x\ry", limit + "x")) {
            draft.reportingApp = bad
            draft.reportingAppVersion = "1"
            assertThrows(IllegalArgumentException::class.java) { draft.review() }
            draft.reportingApp = "Client"
            draft.reportingAppVersion = bad
            assertThrows(IllegalArgumentException::class.java) { draft.review() }
        }
    }

    @Test fun manifestSchema() {
        val report = Draft("Sample").review()
        val schema = "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/manifest.schema.json"
        val json = parse(report.manifest).asJsonObject
        assertEquals(schema, json.string("\$schema"))
        assertFalse(json.has("ufb"))
        val yaml = encodeArchiveManifest(report.manifest).decodeToString()
        assertTrue(yaml.startsWith("\$schema: \"$schema\"\n"))
        val legacy = decodeArchiveManifest(yaml.replaceFirst("\$schema: \"$schema\"", "ufb: \"$REVISION\""))
        legacy.normalizeManifest()
        assertTrue(report.matches(legacy))
        assertEquals(schema, legacy.string("\$schema"))
        assertFalse(legacy.has("ufb"))
        assertThrows(IllegalArgumentException::class.java) {
            json.apply { addProperty("ufb", REVISION) }.normalizeManifest()
        }
        json.remove("ufb")
        json.addProperty("\$schema", "$schema/")
        assertThrows(IllegalArgumentException::class.java) { json.inventory() }
        json.remove("\$schema")
        assertThrows(IllegalArgumentException::class.java) { json.inventory() }
        json.addProperty("ufb", "other")
        assertThrows(IllegalArgumentException::class.java) { json.normalizeManifest() }
    }

    @Test fun legacySubject() {
        val draft = Draft("Message").apply { subject = "Heading"; subjectSource = "generated" }
        val report = draft.review()
        val remote = parse(report.manifest).asJsonObject
        assertFalse(remote.has("title"))
        remote.add("title", remote.remove("subject"))
        assertThrows(IllegalArgumentException::class.java) { remote.normalizeManifest() }
        remote.add("titleSource", remote.remove("subjectSource"))
        remote.normalizeManifest()
        assertTrue(report.matches(remote))
    }

    @Test fun subjects() {
        val draft = Draft("Feedback")
        assertNull(draft.review().subject)
        draft.subjectSource = "generated"
        assertThrows(IllegalArgumentException::class.java) { draft.review() }
        draft.subject = "Contact test@example.org"
        draft.subjectSource = "generated"
        val report = draft.review()
        val file = tmp.newFile()
        report.writeTo(file.outputStream())
        val copy = Report.read(file)
        assertEquals(draft.subject, copy.subject)
        assertEquals("generated", copy.subjectSource)
        assertEquals(listOf("email"), copy.privacy().first().flags)
        val remote = parse(copy.manifest).asJsonObject
        assertTrue(report.matches(remote))
        remote.remove("subjectSource")
        assertFalse(report.matches(remote))
        draft.subject = "🎧".repeat(120)
        assertNull(draft.review().subjectSource)
        draft.subjectSource = "other"
        assertThrows(IllegalArgumentException::class.java) { draft.review() }
        for (bad in listOf(" ", "x\ny", "x\ry", "🎧".repeat(121))) {
            draft.subject = bad
            assertThrows(IllegalArgumentException::class.java) { draft.review() }
        }
        assertThrows(IllegalArgumentException::class.java) { Draft().apply { subject = "Only" }.review() }
    }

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
