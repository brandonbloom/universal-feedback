package org.ufb

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL

/** Implement for authentication or testing. Paths include /ufb and the query. */
fun interface Transport {
    @Throws(IOException::class)
    fun execute(method: String, path: String, contentType: String?, body: ByteArray?): Response
}

/** HTTP status and unparsed response bytes. */
data class Response(val status: Int, val body: ByteArray)

/** Non-success HTTP response. No receiver content appears in the error. */
class HttpError(val status: Int) : IOException("Receiver returned $status")

internal fun checkedOrigin(origin: String): String {
    val uri = URI(origin)
    require(uri.host != null && uri.userInfo == null && uri.query == null && uri.fragment == null)
    require(uri.path in listOf("", "/") && uri.rawPath == uri.path)
    require(uri.scheme == "https" || (uri.scheme == "http" && uri.host in listOf("localhost", "127.0.0.1", "[::1]")))
    return origin.removeSuffix("/")
}

/** Blocking HTTP with fixed-length writes and no redirects. */
internal class HttpTransport(origin: String) : Transport {
    private val base = checkedOrigin(origin)

    override fun execute(method: String, path: String, contentType: String?, body: ByteArray?): Response {
        val connection = URL(base + path).openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 30000
            connection.readTimeout = 30000
            connection.requestMethod = method
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", contentType)
                connection.setFixedLengthStreamingMode(body.size)
                connection.outputStream.use { it.write(body) }
            }
            val status = connection.responseCode
            if (status != 200) return Response(status, byteArrayOf())
            val output = java.io.ByteArrayOutputStream()
            connection.inputStream.use { input ->
                val buffer = ByteArray(8192)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    if (output.size() + n > 32 * CHUNK) throw IOException("Response too large")
                    output.write(buffer, 0, n)
                }
            }
            return Response(status, output.toByteArray())
        } finally {
            connection.disconnect()
        }
    }
}
