package org.ufb

import com.google.gson.*
import com.google.gson.stream.JsonReader
import com.google.gson.stream.JsonToken
import java.util.UUID

// Read one bounded tree, rejecting duplicate members before building the object.
internal fun parse(text: String, skipNumbers: Boolean = false): JsonElement {
    val reader = JsonReader(text.reader())
    reader.strictness = Strictness.STRICT
    fun value(depth: Int): JsonElement {
        require(depth <= 16)
        return when (reader.peek()) {
            JsonToken.BEGIN_OBJECT -> JsonObject().apply {
                reader.beginObject()
                while (reader.hasNext()) {
                    val key = reader.nextName()
                    require(!has(key))
                    add(key, value(depth + 1))
                }
                reader.endObject()
            }
            JsonToken.BEGIN_ARRAY -> JsonArray().apply {
                reader.beginArray()
                while (reader.hasNext()) add(value(depth + 1))
                reader.endArray()
            }
            JsonToken.NUMBER -> if (skipNumbers) {
                reader.skipValue()
                JsonNull.INSTANCE
            } else JsonPrimitive(reader.nextString().toInt())
            JsonToken.STRING -> JsonPrimitive(reader.nextString())
            JsonToken.BOOLEAN -> JsonPrimitive(reader.nextBoolean())
            JsonToken.NULL -> {
                reader.nextNull()
                JsonNull.INSTANCE
            }
            else -> error("Invalid JSON")
        }
    }
    return value(0).also { require(reader.peek() == JsonToken.END_DOCUMENT) }
}

internal fun JsonObject.string(key: String) = get(key).asJsonPrimitive.run { require(isString); asString }
internal fun JsonObject.optional(key: String) = if (has(key) && !get(key).isJsonNull) string(key) else null
internal fun JsonObject.number(key: String) = get(key).asJsonPrimitive.run { require(isNumber); asInt }
internal fun JsonObject.uuid(): UUID {
    val raw = string("id")
    return UUID.fromString(raw).also { require(it.toString().equals(raw, true) && it != UUID(0, 0)) }
}

/** Categories only. Attachment and note indices start at one. */
data class PrivacyCheck(val location: String, val index: Int?, val status: String, val flags: List<String>)

private val rules = mapOf(
    "credential" to Regex("""(?i)\b(password|token|secret|api[_-]?key)\b["'\s]*[:=]\s*[^\s,}]+"""),
    "authorization" to Regex("""(?i)\b(bearer|basic)\s+[\w.+/=-]{6,}"""),
    "private-key" to Regex("-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    "email" to Regex("""[\w.+-]{1,128}@[\w.-]{1,255}\.[a-zA-Z]{2,}"""),
    "known-token" to Regex("(gh[pousr]_|github_pat_|sk-)[a-zA-Z0-9_-]{10,}")
)

internal fun screen(json: JsonObject, parts: List<Artifact>, data: Map<UUID, ByteArray>): List<PrivacyCheck> {
    fun check(location: String, index: Int?, text: String?): PrivacyCheck {
        if (text == null || '\u0000' in text) return PrivacyCheck(location, index, "unchecked", emptyList())
        return PrivacyCheck(location, index, "screened", rules.filterValues { it.containsMatchIn(text) }.keys.sorted())
    }
    val metadata = json.entrySet().filter { it.value.isJsonPrimitive }.map { it.value.asString } +
        parts.flatMap { listOfNotNull(it.name, it.profile, it.source, it.mediaType) }
    return listOf(check("manifest", null, metadata.joinToString("\n"))) + parts.mapIndexed { i, a ->
        val type = a.mediaType
        val supported = type.startsWith("text/") || type == "application/json" || type.endsWith("+json")
        val text = if (supported && a.size <= CHUNK) {
            try { data.getValue(a.id).decodeToString(throwOnInvalidSequence = true) }
            catch (_: java.nio.charset.CharacterCodingException) { null }
        } else null
        check("attachment", i + 1, text)
    }
}
