package org.ufb

import java.io.IOException
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okio.Buffer
import okio.BufferedSink

/** An HTTP status and body, before anything has checked them. */
class Answer(val status: Int, val body: ByteArray)

/**
 * How requests reach a site. Supply your own to add your app's sign-in. It must refuse
 * redirects, because a report goes only where the person agreed.
 */
fun interface Connection {
    /** Perform one request and return every answer, whatever its status. This blocks. */
    @Throws(IOException::class)
    fun execute(method: String, url: String, contentType: String?, body: ByteArray?): Answer
}

/** Hears how much of a request has been sent. */
fun interface Progress {
    fun sent(bytes: Int, total: Int)
}

/** Connects without cookies, passwords, a cache or redirects. */
class DirectConnection @JvmOverloads constructor(private val progress: Progress? = null) : Connection {
    override fun execute(method: String, url: String, contentType: String?, body: ByteArray?): Answer {
        val content = body?.let {
            object : RequestBody() {
                override fun contentType() = contentType?.toMediaType()
                override fun contentLength() = it.size.toLong()
                override fun writeTo(sink: BufferedSink) {
                    var at = 0
                    while (at < it.size) {
                        val size = minOf(it.size - at, 64 shl 10)
                        sink.write(it, at, size)
                        sink.flush()
                        at += size
                        progress?.sent(at, it.size)
                    }
                }
            }
        }
        http.newCall(Request.Builder().url(url).method(method, content).build()).execute().use { response ->
            val answer = Buffer()
            val source = checkNotNull(response.body).source()
            while (source.read(answer, 64 shl 10) >= 0)
                if (answer.size > ANSWER_LIMIT) throw IOException("The answer is too long.")
            return Answer(response.code, answer.readByteArray())
        }
    }

    private companion object {
        const val ANSWER_LIMIT = 4L shl 20

        // OkHttp keeps no cookies, passwords or cache unless asked. Timeouts limit only how long nothing moves.
        val http: OkHttpClient by lazy {
            OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
                .connectTimeout(30, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS)
                .writeTimeout(60, TimeUnit.SECONDS).build()
        }
    }
}

/** Require HTTPS, or HTTP on this device. */
internal fun checkAddress(url: HttpUrl?): HttpUrl {
    if (url == null || url.username.isNotEmpty() || url.password.isNotEmpty() || !url.isHttps && !isLoopback(url.host))
        throw InvalidReport("Use an HTTPS address.")
    return url
}

internal fun checkAddress(url: String) = checkAddress(url.toHttpUrlOrNull())

/** Read an address from a site. A public one can't point into the person's own network. */
internal fun resolve(base: HttpUrl, address: String): HttpUrl {
    val url = checkAddress(base.resolve(address))
    val sameOrigin = url.scheme == base.scheme && url.host == base.host && url.port == base.port
    if (!sameOrigin && isPrivate(url.host) && !isLoopback(base.host))
        throw InvalidReport("This site points to a private address.")
    return url
}

private fun isLoopback(host: String) =
    host.matches(Regex("""localhost|.+\.localhost|::1|127(\.[0-9]{1,3}){3}"""))

private fun isPrivate(host: String) = isLoopback(host) || host.endsWith(".local") ||
    host.contains(Regex("""^(0|10|127|169\.254|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.""")) ||
    host.contains(Regex("^[0-9]+$|^0x")) ||  // One number is an IPv4 address too.
    ':' in host && host.contains(Regex("^(::|f[cd]|fe[89ab])"))
