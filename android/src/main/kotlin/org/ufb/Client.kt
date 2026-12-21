package org.ufb

import com.google.gson.JsonElement
import com.google.gson.JsonObject
import java.io.IOException
import java.util.UUID

/** Receiver limits and optional features. */
data class Capabilities(val ufb: String, val maxBytes: Int, val chunkBytes: Int, val features: List<String>)

/** Durable acceptance of a declaration, independent of upload progress. */
data class Receipt(val id: UUID, val received: String)

/** Next requested byte and completion state for one artifact. */
data class Transfer(val id: UUID, val offset: Int, val complete: Boolean)

/** Reuse the same note across retries. */
data class Note @JvmOverloads constructor(val message: String, val id: UUID = UUID.randomUUID()) {
    init {
        message.checked(16384)
        require(id != UUID(0, 0))
    }
}

/** Untrusted receiver content with the original declaration as JSON. */
data class Submission(val receipt: Receipt, val manifest: String, val transfers: List<Transfer>, val notes: List<Note>)

private const val REPORTS = "/ufb/submissions"

private fun JsonObject.receipt(expected: UUID? = null): Receipt {
    val id = uuid()
    require(expected == null || expected == id)
    val stamp = string("received")
    require(stamp.matches(Regex("""\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d{1,9})?(Z|\+00:00)""")))
    java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", java.util.Locale.US).apply {
        timeZone = java.util.TimeZone.getTimeZone("UTC")
        isLenient = false
    }.parse(stamp.take(19))
    return Receipt(id, stamp)
}

private fun JsonObject.transfer() = Transfer(uuid(), number("offset"), get("complete").asJsonPrimitive.run {
    require(isBoolean)
    asBoolean
})

private fun JsonObject.note() = Note(string("message"), uuid())

private fun JsonObject.submission(expected: UUID? = null): Submission {
    val receipt = receipt(expected)
    val manifest = get("manifest").asJsonObject
    require(manifest.uuid() == receipt.id)
    manifest.normalizeManifest()
    val parts = manifest.inventory()
    val transfers = get("transfers").asJsonArray.map { it.asJsonObject.transfer() }
    require(transfers.size == parts.size)
    for (a in parts) {
        val t = transfers.single { it.id == a.id }
        require(t.offset in 0..a.size && t.complete == (t.offset == a.size))
    }
    return Submission(receipt, manifest.toString(), transfers, get("notes").asJsonArray.map { it.asJsonObject.note() })
}

/** Blocking operations for a worker thread. All delivery is explicit. */
class Client(private val transport: Transport) {
    /** Uses HTTPS or loopback HTTP. The host app supplies network permission. */
    constructor(origin: String) : this(HttpTransport(origin))

    private fun <T> call(path: String, method: String = "GET", body: ByteArray? = null, decode: (JsonElement) -> T): T {
        val type = when {
            body == null -> null
            method == "PUT" -> "application/octet-stream"
            else -> "application/json"
        }
        val response = transport.execute(method, path, type, body)
        if (response.status != 200) throw HttpError(response.status)
        try {
            return decode(parse(response.body.decodeToString(throwOnInvalidSequence = true)))
        } catch (_: Exception) {
            throw IOException("Invalid UFB response")
        }
    }

    /** Discover limits without sharing a report. Compare ufb with REVISION. */
    @Throws(IOException::class)
    fun capabilities(): Capabilities = call("/ufb") {
        with(it.asJsonObject) {
            Capabilities(string("ufb"), number("maxBytes"), number("chunkBytes"),
                get("features").asJsonArray.map { feature -> feature.asString }).also { caps ->
                require(caps.maxBytes > 0 && caps.chunkBytes > 0)
            }
        }
    }

    /** Posts only the reviewed manifest. */
    @Throws(IOException::class)
    fun submit(report: Report): Receipt = call(REPORTS, "POST", report.manifest.toByteArray()) {
        it.asJsonObject.receipt(report.id)
    }

    /** Reads and verifies progress against the declared sizes. */
    @Throws(IOException::class)
    fun read(id: UUID): Submission = call("$REPORTS/$id") { it.asJsonObject.submission(id) }

    /** Lists recent submissions visible to the transport. */
    @Throws(IOException::class)
    fun history(): List<Submission> = call(REPORTS) { array ->
        array.asJsonArray.map { it.asJsonObject.submission() }
    }

    /** Fetches receiver-side screening categories. */
    @Throws(IOException::class)
    fun privacy(id: UUID): List<PrivacyCheck> = call("$REPORTS/$id/privacy") { array ->
        array.asJsonArray.map {
            with(it.asJsonObject) {
                val index = if (get("index")?.isJsonPrimitive == true) number("index") else null
                val location = string("location")
                val status = string("status")
                require(location in listOf("manifest", "attachment", "note"))
                require(status in listOf("pending", "unchecked", "screened"))
                require(if (location == "manifest") index == null else index != null && index > 0)
                // The Go receiver encodes an empty slice as null.
                val flags = get("flags").let { values ->
                    if (values.isJsonNull) emptyList() else values.asJsonArray.map { flag ->
                        require(flag.asJsonPrimitive.isString)
                        flag.asString
                    }
                }
                PrivacyCheck(location, index, status, flags)
            }
        }
    }

    /** Appends a follow-up and verifies the echo. */
    @Throws(IOException::class)
    fun append(id: UUID, note: Note) {
        val body = JsonObject().apply {
            addProperty("id", note.id.toString())
            addProperty("message", note.message)
        }
        call("$REPORTS/$id/notes", "POST", body.toString().toByteArray()) {
            require(it.asJsonObject.note() == note)
        }
    }

    /** Re-reads offsets on each invocation. Retry explicitly after interruption or conflict. */
    @JvmOverloads
    @Throws(IOException::class)
    fun resume(report: Report, chunkBytes: Int = CHUNK) {
        require(chunkBytes in 1..CHUNK)
        if (report.artifacts.isEmpty()) return
        val state = read(report.id)
        if (!report.matches(parse(state.manifest).asJsonObject)) throw IOException("Declaration mismatch")
        for (a in report.artifacts) {
            var offset = state.transfers.single { it.id == a.id }.offset
            while (offset < a.size) {
                val end = minOf(offset + chunkBytes, a.size)
                val path = "$REPORTS/${report.id}/artifacts/${a.id}?offset=$offset"
                call(path, "PUT", report.chunk(a.id, offset, end)) {
                    require(it.asJsonObject.transfer() == Transfer(a.id, end, end == a.size))
                }
                offset = end
            }
        }
    }
}
