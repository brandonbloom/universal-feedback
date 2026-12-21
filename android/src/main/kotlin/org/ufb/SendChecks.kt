package org.ufb

import java.io.IOException
import java.util.concurrent.TimeUnit
import okhttp3.OkHttpClient
import okhttp3.Request

private const val MAX_BYTES = 32 * 1024
private const val MAX_RULES = 16
private val fields = setOf("id", "ifMissing", "message", "whenContains")
private val identifier = Regex("[a-z][a-z0-9-]{0,47}")

private fun String.validLine(limit: Int) =
    isNotBlank() && codePointCount(0, length) <= limit &&
        none { it < ' ' || it == '\u007f' || it == '\u0085' || it == '\u2028' || it == '\u2029' } &&
        encodeToByteArray().decodeToString() == this

private fun String.asciiLower() = buildString(length) {
    for (c in this@asciiLower) append(if (c in 'A'..'Z') c.lowercaseChar() else c)
}

/** A literal, advisory rule. Invalid rules are ignored during evaluation. */
data class SendCheck @JvmOverloads constructor(
    val id: String, val ifMissing: String, val message: String, val whenContains: String? = null
) {
    internal fun valid() = identifier.matches(id) && ifMissing in listOf("message", "file", "image", "video") &&
        message.validLine(200) && whenContains?.validLine(64) != false
}

/** Origin of a suggestion, independent of its untrusted text and identifier. */
enum class SendCheckSource { LOCAL, DESTINATION }

/** A missing item to show before the user chooses whether to continue. */
data class SendFinding(val source: SendCheckSource, val rule: SendCheck)

/** Optional discovery and offline evaluation. Neither operation submits a report. */
object SendChecks {
    const val SCHEMA = "https://brandonbloom.github.io/universal-feedback/spec/$REVISION/destination.schema.json"

    private fun valid(rules: List<SendCheck>) =
        if (rules.size > MAX_RULES) emptyList() else rules.filter { it.valid() }.distinctBy { it.id }

    /** Reads only sendChecks. Throws IOException for invalid descriptors or a mismatched draft. */
    @JvmStatic
    @Throws(IOException::class)
    fun parseDescriptor(bytes: ByteArray): List<SendCheck> {
        if (bytes.size > MAX_BYTES) throw IOException("Descriptor too large")
        val root = try {
            val text = bytes.decodeToString(throwOnInvalidSequence = true)
            parse(text, skipNumbers = true).asJsonObject.also { require(it.string("\$schema") == SCHEMA) }
        } catch (_: Exception) {
            throw IOException("Invalid destination descriptor")
        }
        val rules = root["sendChecks"]?.takeIf { it.isJsonArray }?.asJsonArray ?: return emptyList()
        if (rules.size() > MAX_RULES) return emptyList()
        return valid(rules.mapNotNull { item ->
            if (!item.isJsonObject) return@mapNotNull null
            val obj = item.asJsonObject
            if (!fields.containsAll(obj.keySet()) || obj.entrySet().any { (_, value) ->
                    !value.isJsonPrimitive || !value.asJsonPrimitive.isString
                }) return@mapNotNull null
            SendCheck(obj["id"]?.asString ?: return@mapNotNull null,
                obj["ifMissing"]?.asString ?: return@mapNotNull null,
                obj["message"]?.asString ?: return@mapNotNull null, obj["whenContains"]?.asString)
        })
    }

    // An isolated client has no cookie jar, authenticators or host interceptors.
    private val http by lazy {
        OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .retryOnConnectionFailure(false).callTimeout(30, TimeUnit.SECONDS).build()
    }

    /** Blocking anonymous GET. Call only after an explicit destination lookup. */
    @JvmStatic
    @Throws(IOException::class)
    fun discover(origin: String): List<SendCheck> {
        val request = Request.Builder().url(checkedOrigin(origin) + "/.well-known/ufb.json").build()
        http.newCall(request).execute().use { response ->
            if (response.code != 200) throw HttpError(response.code)
            val body = response.peekBody(MAX_BYTES + 1L)
            return parseDescriptor(body.bytes())
        }
    }

    internal fun evaluate(message: String?, files: Collection<Artifact>, local: List<SendCheck>,
                          discovered: List<SendCheck>): List<SendFinding> {
        val text = message.orEmpty().asciiLower()
        fun findings(source: SendCheckSource, rules: List<SendCheck>) = valid(rules).mapNotNull { rule ->
            val trigger = rule.whenContains
            if (trigger != null && trigger.asciiLower() !in text) return@mapNotNull null
            val missing = when (rule.ifMissing) {
                "message" -> text.isBlank()
                "file" -> files.isEmpty()
                else -> files.none { it.mediaType.startsWith(rule.ifMissing + "/") }
            }
            if (missing) SendFinding(source, rule) else null
        }
        return findings(SendCheckSource.LOCAL, local) + findings(SendCheckSource.DESTINATION, discovered)
    }
}
