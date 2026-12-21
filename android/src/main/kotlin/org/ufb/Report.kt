package org.ufb

import com.google.gson.JsonObject
import java.io.ByteArrayInputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.Collections
import java.util.UUID
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream

const val REVISION = "2026.12.20"
const val MANIFEST_SCHEMA = "https://brandonbloom.github.io/universal-feedback/spec/$REVISION/manifest.schema.json"
internal const val SCHEMA_KEY = "\$schema"
internal const val CHUNK = 1024 * 1024
private const val LIMIT = 128 * CHUNK
private const val MANIFEST_LIMIT = 128 * 1024

internal fun String.checked(max: Int = 128): String {
    require(isNotBlank() && codePointCount(0, length) <= max && encodeToByteArray(throwOnInvalidSequence = true).isNotEmpty())
    return this
}

private fun ByteArray.digest() = MessageDigest.getInstance("SHA-256").digest(this)
    .joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }

/** Display metadata. Only the UUID contributes to the ZIP path. */
data class Artifact(
    val id: UUID, val name: String, val mediaType: String, val size: Int,
    val sha256: String, val profile: String, val source: String?
) {
    init {
        name.checked()
        profile.checked()
        source?.checked()
        require(mediaType.checked().matches(Regex("[a-z0-9.+-]+/[a-z0-9.+-]+")))
        require(size in 1..LIMIT && sha256.matches(Regex("[0-9a-f]{64}")))
    }

    internal val path get() = "artifacts/$id"
}

/** Local composition. Each review creates a new submission identity. */
class Draft @JvmOverloads constructor(var message: String? = null) {
    /** Optional single-line summary. Editing it clears generated provenance. */
    var subject: String? = null
        set(value) {
            if (value != field) subjectSource = null
            field = value
        }
    /** Set to "generated" after assigning an unedited machine suggestion. */
    var subjectSource: String? = null
    var app: String? = null
    /** Name of the reporting client. Supply together with reportingAppVersion. */
    var reportingApp: String? = null
    /** Version of the reporting client. Supply together with reportingApp. */
    var reportingAppVersion: String? = null
    var component: String? = null
    var traceId: String? = null
    private val files = linkedMapOf<Artifact, ByteArray>()

    /** Copies the selected bytes and returns a handle for removal. */
    @JvmOverloads
    fun attach(name: String, mediaType: String, bytes: ByteArray, profile: String = "file", source: String? = null): UUID {
        require(files.size < 16 && bytes.size in 1..(LIMIT - files.keys.sumOf { it.size }))
        val data = bytes.copyOf()
        val id = UUID.randomUUID()
        files[Artifact(id, name, mediaType, data.size, data.digest(), profile, source)] = data
        return id
    }

    /** Removes evidence from future snapshots. */
    fun remove(id: UUID): Boolean = files.keys.removeAll { it.id == id }

    /** Checks the editable draft offline, including empty drafts that cannot be reviewed yet. */
    @JvmOverloads
    fun sendFindings(local: List<SendCheck> = emptyList(), discovered: List<SendCheck> = emptyList()) =
        SendChecks.evaluate(message, files.keys, local, discovered)

    /** Freeze media comments with their targets. The editable draft stays unchanged. */
    fun review(comments: List<MediaComment>): Report {
        val data = annotationBytes(comments, files.keys)
        val id = attach("annotations.json", "application/json", data, "annotations")
        return try {
            review()
        } finally {
            remove(id)
        }
    }

    /** Freezes the exact content to preview, save or retry. */
    fun review(): Report {
        val json = JsonObject().apply {
            addProperty(SCHEMA_KEY, MANIFEST_SCHEMA)
            addProperty("id", UUID.randomUUID().toString())
            message?.let { addProperty("message", it) }
            subject?.let { addProperty("subject", it) }
            subjectSource?.let { addProperty("subjectSource", it) }
            app?.let { addProperty("app", it) }
            reportingApp?.let { addProperty("reportingApp", it) }
            reportingAppVersion?.let { addProperty("reportingAppVersion", it) }
            component?.let { addProperty("component", it) }
            traceId?.let { addProperty("traceId", it) }
            add("artifacts", com.google.gson.JsonArray().also { array ->
                for (a in files.keys) array.add(JsonObject().apply {
                    addProperty("id", a.id.toString())
                    addProperty("name", a.name)
                    addProperty("mediaType", a.mediaType)
                    addProperty("size", a.size)
                    addProperty("sha256", a.sha256)
                    addProperty("profile", a.profile)
                    a.source?.let { addProperty("source", it) }
                })
            })
        }
        return Report(json.toString(), files.mapKeys { it.key.id })
    }
}

// Normalize archived reports and responses from older receivers before validation.
internal fun JsonObject.normalizeManifest() {
    if (has("ufb")) {
        require(!has(SCHEMA_KEY) && string("ufb") == REVISION)
        remove("ufb")
        addProperty(SCHEMA_KEY, MANIFEST_SCHEMA)
    }
    if (!has("title") && !has("titleSource")) return
    require(!has("subject") && !has("subjectSource"))
    remove("title")?.let { add("subject", it) }
    remove("titleSource")?.let { add("subjectSource", it) }
}

internal fun JsonObject.inventory(): List<Artifact> {
    require(keySet().all { it in setOf(SCHEMA_KEY, "id", "message", "subject", "subjectSource", "app",
        "reportingApp", "reportingAppVersion", "component", "traceId", "artifacts") })
    require(has(SCHEMA_KEY) && string(SCHEMA_KEY) == MANIFEST_SCHEMA)
    uuid()
    val subject = optional("subject")
    val reportingApp = optional("reportingApp")
    val version = optional("reportingAppVersion")
    require((reportingApp == null) == (version == null))
    for (label in listOfNotNull(subject, reportingApp, version)) {
        label.checked(120)
        require('\n' !in label && '\r' !in label)
    }
    optional("subjectSource")?.let { require(it == "generated" && subject != null) }
    optional("app")?.checked()
    optional("component")?.checked()
    optional("traceId")?.let { require(it.matches(Regex("[0-9a-f]{32}"))) }
    val message = optional("message")?.checked(16384)
    val entries = if (has("artifacts")) get("artifacts").asJsonArray else com.google.gson.JsonArray()
    require(entries.size() <= 16 && (message != null || entries.size() > 0))
    val parts = entries.map {
        with(it.asJsonObject) {
            require(keySet().all { key -> key in setOf("id", "name", "mediaType", "size", "sha256", "profile", "source") })
            Artifact(uuid(), string("name"), string("mediaType"), number("size"), string("sha256"),
                if (has("profile")) string("profile") else "file", optional("source"))
        }
    }
    require(parts.map { it.id }.distinct().size == parts.size && parts.sumOf { it.size.toLong() } <= LIMIT)
    return Collections.unmodifiableList(parts)
}

/** Immutable in-memory snapshot. Retain this instance or its archive across retries. */
class Report private constructor(val manifest: String, private val data: Map<UUID, ByteArray>, json: JsonObject) {
    val id = json.uuid()
    val message = json.optional("message")
    val subject = json.optional("subject")
    val subjectSource = json.optional("subjectSource")
    val app = json.optional("app")
    val reportingApp = json.optional("reportingApp")
    val reportingAppVersion = json.optional("reportingAppVersion")
    val component = json.optional("component")
    val traceId = json.optional("traceId")
    val artifacts = json.inventory()

    internal fun matches(remote: JsonObject): Boolean =
        remote.uuid() == id && remote.inventory() == artifacts &&
            remote.optional("subject") == subject && remote.optional("subjectSource") == subjectSource &&
            remote.optional("message") == message && remote.optional("app") == app &&
            remote.optional("reportingApp") == reportingApp &&
            remote.optional("reportingAppVersion") == reportingAppVersion &&
            remote.optional("component") == component && remote.optional("traceId") == traceId

    init {
        require(manifest.toByteArray().size <= MANIFEST_LIMIT)
    }

    /** Opens an independent preview stream. */
    fun open(id: UUID): InputStream = ByteArrayInputStream(data.getValue(id))

    internal fun chunk(id: UUID, start: Int, end: Int) = data.getValue(id).copyOfRange(start, end)

    /** Screens metadata and supported text locally. */
    fun privacy(): List<PrivacyCheck> = screen(parse(manifest).asJsonObject, artifacts, data)

    /** Writes a complete stored ZIP and closes the destination. */
    @Throws(IOException::class)
    fun writeTo(output: OutputStream) {
        ZipOutputStream(output).use { zip ->
            fun entry(path: String, bytes: ByteArray) {
                zip.putNextEntry(ZipEntry(path).apply {
                    method = ZipEntry.STORED
                    size = bytes.size.toLong()
                    compressedSize = size
                    crc = CRC32().apply { update(bytes) }.value
                })
                zip.write(bytes)
                zip.closeEntry()
            }
            entry("feedback.yaml", encodeArchiveManifest(manifest))
            artifacts.forEach { entry(it.path, data.getValue(it.id)) }
        }
    }

    companion object {
        internal operator fun invoke(manifest: String, data: Map<UUID, ByteArray>) =
            Report(manifest, data, parse(manifest).asJsonObject)

        /** Loads a complete archive, checking membership, sizes, CRCs and SHA-256. */
        @JvmStatic
        @Throws(IOException::class)
        fun read(file: File): Report = try {
            ZipFile(file).use { readZip(it) }
        } catch (e: RuntimeException) {
            throw IOException("Invalid UFB archive", e)
        }

        private fun readZip(zip: ZipFile): Report {
            require(zip.size() in 1..17)
            val entries = zip.entries().asSequence().associateBy { it.name }
            require(entries.size == zip.size())
            fun bytes(path: String, limit: Int): ByteArray {
                val e = requireNotNull(entries[path])
                require(e.method == ZipEntry.STORED && e.size == e.compressedSize && e.size in 1..limit.toLong())
                val data = ByteArray(e.size.toInt())
                java.io.DataInputStream(zip.getInputStream(e)).use {
                    it.readFully(data)
                    require(it.read() == -1)
                }
                require(CRC32().apply { update(data) }.value == e.crc)
                return data
            }
            val text = bytes("feedback.yaml", MANIFEST_LIMIT).decodeToString(throwOnInvalidSequence = true)
            val json = decodeArchiveManifest(text).apply { normalizeManifest() }
            val manifest = json.toString()
            val parts = json.inventory()
            require(parts.size + 1 == entries.size)
            val data = parts.associate { a ->
                val payload = bytes(a.path, a.size)
                require(payload.size == a.size && payload.digest() == a.sha256)
                a.id to payload
            }
            return Report(manifest, data, json)
        }
    }
}
