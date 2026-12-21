package org.ufb

import com.google.gson.JsonArray
import com.google.gson.JsonObject

// This YAML profile has no aliases, tags, nested collector data or implicit types.
internal fun encodeArchiveManifest(manifest: String): ByteArray {
    val root = parse(manifest).asJsonObject
    val files = root.remove("artifacts")?.asJsonArray ?: JsonArray()
    return buildString {
        fun fields(record: JsonObject, nested: Boolean) {
            var indent = if (nested) "  - " else ""
            for ((name, value) in record.entrySet()) {
                if (value.isJsonNull) continue
                append(indent).append(name).append(": ")
                appendLine(value.toString().replace("\u0085", "\\u0085"))
                if (nested) indent = "    "
            }
        }
        fields(root, false)
        appendLine(if (files.size() == 0) "artifacts: []" else "artifacts:")
        for (file in files) fields(file.asJsonObject, true)
    }.toByteArray().also { require(it.size <= 128 * 1024) }
}

internal fun decodeArchiveManifest(text: String): JsonObject {
    val root = JsonObject()
    val files = JsonArray()
    var inList = false
    var item: JsonObject? = null
    val field = Regex("""(  - |    )?(${Regex.escape(SCHEMA_KEY)}|[a-zA-Z][a-zA-Z0-9]*): (.+)""")
    for (line in text.lineSequence()) {
        if (line.isEmpty()) continue
        if (line == "artifacts:" || line == "artifacts: []") {
            require(!root.has("artifacts"))
            root.add("artifacts", files)
            inList = line == "artifacts:"
            continue
        }
        val (prefix, key, raw) = requireNotNull(field.matchEntire(line)).destructured
        if (prefix.isEmpty()) inList = false
        if (prefix == "  - ") {
            require(inList && files.size() < 16)
            item = JsonObject()
            files.add(item)
        }
        val record = if (prefix.isEmpty()) root else {
            require(inList)
            requireNotNull(item)
        }
        require(!record.has(key))
        require(if (key == "size") raw.matches(Regex("[1-9][0-9]*")) else raw.startsWith('"'))
        record.add(key, parse(raw))
    }
    return root
}
