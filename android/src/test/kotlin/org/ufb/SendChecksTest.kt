package org.ufb

import java.net.ServerSocket
import java.io.IOException
import java.net.InetAddress
import java.util.concurrent.FutureTask
import org.junit.Assert.*
import org.junit.Test

class SendChecksTest {
    private val rule = SendCheck("screen", "image", "Show the screen?", "SCREEN.*")
    private val json = """{"id":"screen","ifMissing":"image","message":"Show the screen?","whenContains":"SCREEN.*"}"""
    private fun descriptor(entries: String) =
        """{"${"$"}schema":"${SendChecks.SCHEMA}","sendChecks":[$entries]}""".toByteArray()

    @Test fun independentSourcesAndEditableEvidence() {
        val draft = Draft(" \t ")
        val rules = listOf("message", "file", "video", "image").map { SendCheck(it, it, "Missing?") }
        fun missing() = draft.sendFindings(rules).map { it.rule.ifMissing }
        assertEquals(listOf("message", "file", "video", "image"), missing())
        draft.message = "Screen capture"
        assertTrue(draft.sendFindings(listOf(rule)).isEmpty())
        draft.message = "See scReen.* here"
        val remote = SendChecks.parseDescriptor(descriptor(json))
        val local = rule.copy(message = "Local")
        assertEquals(listOf(SendFinding(SendCheckSource.LOCAL, local), SendFinding(SendCheckSource.DESTINATION, rule)),
            draft.sendFindings(listOf(rule.copy(message = ""), local, rule), remote))
        draft.attach("image.png", "text/plain", byteArrayOf(1))
        assertEquals(listOf("video", "image"), missing())
        val image = draft.attach("a", "image/png", byteArrayOf(1))
        draft.attach("b", "video/mp4", byteArrayOf(1))
        assertTrue(missing().isEmpty())
        draft.remove(image)
        assertEquals(listOf("image"), missing())
        draft.message = "É"
        assertTrue(draft.sendFindings(listOf(rule.copy(whenContains = "é"))).isEmpty())
    }

    @Test fun ignoreInvalidEntriesAndKeepFirstValid() {
        val invalid = listOf("null", "1.2", "{}", json.replace("image", "audio"),
            json.replace("screen", "Bad"), json.replace("\"SCREEN.*\"", "null"),
            json.replace("\"SCREEN.*\"", "3"), json.replace("SCREEN.*", " "),
            json.replace("SCREEN.*", "\\u007f"), json.replace("SCREEN.*", "\\ud800"),
            json.replace("Show", "\\n"), json.replace("{", """{"extra":true,"""))
        val entries = invalid + json + json.replace("Show", "Second")
        assertEquals(listOf(rule), SendChecks.parseDescriptor(descriptor(entries.joinToString())))
        assertTrue(SendChecks.parseDescriptor(descriptor(List(17) { json }.joinToString())).isEmpty())
        assertTrue(Draft("screen.*").sendFindings(List(17) { rule }).isEmpty())
    }

    @Test fun scalarLimits() {
        val emoji = "😀"
        val max = rule.copy(id = "a" + "-".repeat(47), message = emoji.repeat(200), whenContains = emoji.repeat(64))
        val draft = Draft(max.whenContains + emoji)
        assertEquals(max, draft.sendFindings(listOf(max)).single().rule)
        assertTrue(draft.sendFindings(listOf(max.copy(id = max.id + "a"), max.copy(message = max.message + emoji),
            max.copy(whenContains = max.whenContains + emoji))).isEmpty())
    }

    @Test fun strictDescriptor() {
        val exact = descriptor(json).decodeToString().padEnd(32768).toByteArray()
        assertEquals(listOf(rule), SendChecks.parseDescriptor(exact))
        for (bad in listOf(exact + 32.toByte(), byteArrayOf(-1), "{}".toByteArray(),
            descriptor(json).decodeToString().replace(REVISION, "unknown").toByteArray())) {
            assertThrows(IOException::class.java) { SendChecks.parseDescriptor(bad) }
        }
        for (origin in listOf("http://example.org", "https://user@example.org", "https://example.org/path",
            "https://example.org?query", "https://example.org#fragment")) {
            assertThrows(IllegalArgumentException::class.java) { SendChecks.discover(origin) }
        }
    }

    @Test fun explicitAnonymousLookup() {
        ServerSocket(0, 3, InetAddress.getByName("127.0.0.1")).use { server ->
            server.soTimeout = 5000
            val origin = "http://127.0.0.1:${server.localPort}"
            val responses = FutureTask {
                for ((index, status) in listOf(200, 302, 200).withIndex()) {
                    server.accept().use { socket ->
                        socket.soTimeout = 5000
                        val input = socket.getInputStream().bufferedReader()
                        assertEquals("GET /.well-known/ufb.json HTTP/1.1", input.readLine())
                        while (true) {
                            val header = input.readLine() ?: error("Incomplete request")
                            if (header.isEmpty()) break
                            assertFalse(header.substringBefore(':').lowercase() in listOf("cookie", "authorization", "referer"))
                        }
                        val headers = "HTTP/1.1 $status Test\r\nConnection: close\r\n" +
                            "Set-Cookie: test=1\r\nLocation: $origin/other\r\n\r\n"
                        socket.getOutputStream().write(headers.toByteArray() + descriptor(json) +
                            if (index == 2) ByteArray(32768) { 32 } else byteArrayOf())
                    }
                }
            }
            Thread(responses).start()
            val discovered = SendChecks.discover("$origin/")
            assertEquals(rule, Draft("screen.*").sendFindings(discovered = discovered).single().rule)
            assertEquals(302, assertThrows(HttpError::class.java) { SendChecks.discover(origin) }.status)
            assertThrows(IOException::class.java) { SendChecks.discover(origin) }
            responses.get()
        }
    }
}
