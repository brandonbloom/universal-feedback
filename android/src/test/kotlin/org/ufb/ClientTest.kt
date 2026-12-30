package org.ufb

import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.util.Collections
import java.util.UUID
import kotlin.concurrent.thread
import org.junit.Assert.*
import org.junit.Test

/** Answers in order and remembers the requests. */
private class Script(vararg answers: Pair<Int, String>) : Connection {
    data class Sent(val method: String, val url: String, val type: String?, val body: ByteArray?)

    private val answers = ArrayDeque(answers.toList())
    val requests = mutableListOf<Sent>()

    override fun execute(method: String, url: String, contentType: String?, body: ByteArray?): Answer {
        requests.add(Sent(method, url, contentType, body))
        return answers.removeFirst().let { (status, text) -> Answer(status, text.encodeToByteArray()) }
    }
}

class ClientTest {
    private val url = "https://example.org/feedback"

    private fun site(json: String, page: String = "https://example.org") = Client(Script(200 to json)).find(page)

    @Test fun find() {
        val script = Script(200 to """
            {"name": " Cork\u202eboard ", "visibility": "public", "privacy": "/privacy", "form": [],
             "send": {"url": "/feedback", "maxBytes": 5, "later": true},
             "tracker": {"page": "/mine", "reports": "https://10.0.0.1/"}}""")
        assertEquals(
            Site("Cork board", Visibility.PUBLIC, "https://example.org/privacy", Destination(url, maxBytes = 5, later = true),
                null, "https://example.org/mine", null),
            Client(script).find(" example.org/board?private=yes#here "))
        assertEquals(listOf("https://example.org/.well-known/ufb.json"), script.requests.map { it.url })
    }

    @Test fun addresses() {
        val site = site("""{"email": "sam@example.org", "visibility": "friends"}""")
        assertEquals("sam@example.org", site.email)
        assertNull(site.visibility)
        val bad = listOf("http://example.org/", "https://127.0.0.1/", "https://192.168.1.4/", "https://printer.local/",
            "https://[::1]/", "https://[fd00::1]/", "https://2130706433/", "https://sam@example.org/", "javascript:alert(1)")
        for (json in bad.map { """{"send": {"url": "$it"}}""" } + listOf("{}", "[]", "x"))
            assertThrows(json, InvalidReport::class.java) { site(json) }
        site("""{"send": {"url": "http://localhost:8080/x"}}""", "http://127.0.0.1:9000")
        for (page in listOf("http://example.org", "https://a:b@example.org", "file:///etc", ""))
            assertThrows(page, InvalidReport::class.java) { site("{}", page) }
    }

    @Test fun send() {
        val script = Script(202 to "Thanks!")
        assertEquals(Delivery(null, null, null, emptyList()), Client(script).send(Report("Hi"), Destination(url)))
        assertEquals("POST" to "text/markdown", script.requests.single().let { it.method to it.type })
        val refused = assertThrows(RefusedReport::class.java) {
            Client(Script(413 to """{"detail": "Too big"}""")).send(Report("Hi"), Destination(url))
        }
        assertEquals(413 to "Too big", refused.status to refused.detail)
    }

    @Test fun lateFiles() {
        val report = Report("Hi", files = mapOf("attachments/a" to ByteArray(2000)))
        val script = Script(201 to """{"ref": "#4", "page": "https://10.0.0.1/",
            "uploads": {"attachments/a": "/up/1", "attachments/b": "/up/2"}}""", 204 to "")
        var stored: Delivery? = null
        val result = Client(script).send(report, Destination(url, maxBytes = 1000, later = true)) { stored = it }
        assertEquals(listOf("attachments/a", "attachments/b"), stored?.missing)
        assertEquals(Delivery("#4", null, null, listOf("attachments/b")), result)
        assertEquals(listOf(url, "https://example.org/up/1"), script.requests.map { it.url })
        assertEquals(2000, script.requests[1].body?.size)

        // Without permission to follow, nothing is sent.
        assertThrows(InvalidReport::class.java) { Client(Script()).send(report, Destination(url, maxBytes = 1000)) }
    }

    @Test fun redirectsAreRefused() {
        ServerSocket(0, 5, InetAddress.getLoopbackAddress()).use { server ->
            val lines = Collections.synchronizedList(mutableListOf<String>())
            thread(isDaemon = true) {
                while (true) {
                    val socket = try { server.accept() } catch (_: IOException) { break }
                    socket.use {
                        val input = it.getInputStream().bufferedReader()
                        lines.add(input.readLine())
                        val length = generateSequence { input.readLine().ifEmpty { null } }.toList()
                            .first { line -> line.startsWith("Content-Length:") }.substringAfter(": ").toInt()
                        repeat(length) { input.read() }
                        it.getOutputStream().write(
                            "HTTP/1.1 307 Moved\r\nLocation: /elsewhere\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".encodeToByteArray())
                    }
                }
            }
            val sent = mutableListOf<Int>()
            val client = Client(DirectConnection { bytes, _ -> sent.add(bytes) })
            val refused = assertThrows(RefusedReport::class.java) {
                client.send(Report("Hi"), Destination("http://127.0.0.1:${server.localPort}/feedback"))
            }
            assertEquals(307, refused.status)
            assertEquals(listOf("POST /feedback HTTP/1.1"), lines)
            assertEquals(1, sent.size)
        }
    }

    /** Run with UFB_TEST_SINK set to the origin of a disposable `ufb-server sink --tracker`. */
    @Test fun liveSink() {
        val origin = System.getenv("UFB_TEST_SINK")
        org.junit.Assume.assumeNotNull(origin)
        val client = Client()
        val site = client.find(origin)
        val destination = site.send!!.copy(maxBytes = 1000)
        val report = Report("Android report", mapOf("app" to "Android"), mapOf("attachments/🎧.bin" to ByteArray(100_000)))
        val sent = client.send(report, destination)
        assertEquals(emptyList<String>(), sent.missing)
        assertEquals(sent.ref, client.send(report, destination).ref)

        client.reply(sent.report!!, Report("More"))
        val tracked = client.read(sent.report!!)
        assertEquals(report.id, UUID.fromString(tracked.id))
        assertEquals(listOf("More"), tracked.messages.map { it.text })
        assertTrue(client.reports(site.reports!!).reports.any { it.id == tracked.id })
        client.remove(sent.report!!)
        assertEquals(410, assertThrows(RefusedReport::class.java) { client.send(report, destination) }.status)
    }
}
