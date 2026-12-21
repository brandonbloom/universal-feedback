package org.ufb

import java.io.IOException
import java.net.ServerSocket
import org.junit.Assert.*
import org.junit.Assume.assumeNotNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ReceiverTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun goInterop() {
        val cli = System.getProperty("ufbCli")
        assumeNotNull(cli)
        fun command(vararg args: String) = ProcessBuilder(cli, *args).directory(tmp.root).inheritIO().start()
        val port = ServerSocket(0, 1, java.net.InetAddress.getByName("127.0.0.1")).use { it.localPort }
        require(port != 8787)
        val server = command("serve", "-port", port.toString())
        try {
            val client = Client("http://127.0.0.1:$port")
            val draft = Draft("Synthetic")
            draft.attach("sample.txt", "text/plain", "secret=sample".toByteArray())
            val file = tmp.newFile("sample.ufb")
            draft.review().writeTo(file.outputStream())
            assertEquals(0, command("verify", file.name).waitFor())
            assertEquals(0, command("pack", "-message", "Sample", "note.ufb").waitFor())
            assertTrue(Report.read(tmp.root.resolve("note.ufb")).artifacts.isEmpty())
            val report = Report.read(file)
            for (attempt in 1..50) {
                try {
                    assertEquals(REVISION, client.capabilities().ufb)
                    break
                } catch (_: java.net.ConnectException) {
                    Thread.sleep(50)
                }
            }
            check(server.isAlive)
            val receipt = client.submit(report)
            assertEquals(receipt, client.submit(report))
            assertEquals("pending", client.privacy(report.id).last().status)
            val http = HttpTransport("http://127.0.0.1:$port")
            val interrupted = Client { method, path, type, bytes ->
                val result = http.execute(method, path, type, bytes)
                if (method == "PUT") throw IOException("Lost acknowledgment")
                result
            }
            assertThrows(IOException::class.java) { interrupted.resume(report, 4) }
            assertEquals(4, client.read(report.id).transfers.single().offset)
            client.resume(report, 4)
            client.resume(report)
            assertTrue(client.privacy(report.id).last().flags.contains("credential"))
            val note = Note("Synthetic follow-up")
            client.append(report.id, note)
            client.append(report.id, note)
            val saved = client.history().single()
            assertTrue(saved.transfers.single().complete)
            assertEquals(listOf(note), saved.notes)
        } finally {
            server.destroy()
            server.waitFor()
        }
    }
}
