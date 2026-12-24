package org.ufb

import com.google.gson.JsonArray
import com.google.gson.JsonElement
import com.google.gson.JsonObject
import com.google.gson.JsonParseException
import com.google.gson.JsonParser
import java.io.IOException
import okhttp3.HttpUrl

/** An answer other than success. The [detail] is the receiver's own words, so show it as plain text. */
class RefusedReport(val status: Int, val detail: String?) : IOException("The receiver answered $status.")

/** Whether anyone can read the reports that a site takes. */
enum class Visibility { PUBLIC, PRIVATE }

/**
 * An address that takes reports, and what it accepts.
 *
 * @property accepts Media types.
 * @property maxBytes Null if the site gives no limit.
 * @property later Whether files may follow a report.
 */
data class Destination @JvmOverloads constructor(
    val url: String,
    val accepts: List<String> = listOf("text/markdown", "application/zip"),
    val maxBytes: Long? = null,
    val later: Boolean = false
)

/**
 * Where a site takes feedback, in its own words. Show the name, address and visibility to the
 * person before sending.
 *
 * @property visibility Null if the site doesn't say.
 * @property privacy The address of a privacy page.
 * @property send Null if the site takes feedback only by email.
 * @property email Null if the site has an address for reports.
 * @property trackerPage The person's own reports as a web page.
 * @property reports The person's own reports, for [Client.reports].
 */
data class Site(
    val name: String?,
    val visibility: Visibility?,
    val privacy: String?,
    val send: Destination?,
    val email: String?,
    val trackerPage: String?,
    val reports: String?
)

/**
 * What a receiver said after storing a report.
 *
 * @property ref A short name for the report, such as Corkboard #45.
 * @property page A web page to follow the report. Keep it private, because it may work for anyone.
 * @property report The report's address for [Client.read], [Client.reply] and [Client.remove].
 * @property missing Paths of files that still have to arrive.
 */
data class Delivery(val ref: String?, val page: String?, val report: String?, val missing: List<String>)

/** One message in the conversation about a report. */
data class TrackedMessage(val id: String?, val time: String?, val fromTeam: Boolean, val text: String?)

/**
 * A sent report, as its tracker describes it.
 *
 * @property report The report's address.
 * @property received When it arrived, in RFC 3339 form.
 * @property status A few words from the team, such as Fixed in 2.5.
 * @property needsReply Whether the team is waiting for an answer.
 * @property missing Paths of files that haven't arrived.
 * @property messages The conversation, oldest first. Lists leave it out.
 */
data class TrackedReport(
    val report: String,
    val received: String,
    val id: String?,
    val ref: String?,
    val page: String?,
    val subject: String?,
    val status: String?,
    val needsReply: Boolean,
    val missing: List<String>,
    val messages: List<TrackedMessage>
)

/** One page of reports, and the address of the next one if there is one. */
data class TrackedPage(val reports: List<TrackedReport>, val next: String?)

/** Called once the message itself is safe, before files follow. */
fun interface Stored {
    fun stored(delivery: Delivery)
}

/** Talks to receivers. Every call blocks, so use a worker thread. */
class Client @JvmOverloads constructor(private val connection: Connection = DirectConnection()) {
    /**
     * Find out where a site takes feedback. Only the site's origin is contacted. Call this when
     * the person opens feedback.
     *
     * @param page A domain, or the address of a page on the site.
     */
    @Throws(IOException::class)
    fun find(page: String): Site {
        val text = page.trim()
        val base = checkAddress(if ("://" in text) text else "https://$text").newBuilder()
            .encodedPath("/.well-known/ufb.json").query(null).fragment(null).build()
        val body = request("GET", base)
        val site = if (body.size > 32 shl 10) null else parse(body)
        return readSite(site ?: throw InvalidReport("This site’s feedback description can’t be read."), base)
    }

    /**
     * Send a report that the person approved. Sending the same one again is safe.
     *
     * If the report is larger than the site accepts and the site allows it, the files follow
     * the message.
     */
    @JvmOverloads
    @Throws(IOException::class)
    fun send(report: Report, destination: Destination, stored: Stored? = null): Delivery {
        val url = checkAddress(destination.url)
        val limit = destination.maxBytes ?: Long.MAX_VALUE
        var sending = report
        var (type, body) = encode(sending, destination.accepts)
        if (body.size > limit && report.files.isNotEmpty() && destination.later) {
            sending = report.withoutFiles()
            encode(sending, destination.accepts).let { type = it.first; body = it.second }
        }
        if (body.size > limit) throw InvalidReport("This report is larger than the site accepts.")

        // The report is stored, whatever the answer says.
        val answer = parse(request("POST", url, type, body)) ?: JsonObject()
        val uploads = answer.child("uploads") ?: JsonObject()
        var delivery = Delivery(answer.text("ref"), answer.link("page", url), answer.link("report", url),
            uploads.keySet().sorted())
        stored?.stored(delivery)
        for (path in delivery.missing) {
            val file = report.files[path]
            val address = uploads.text(path)
            if (file == null || address == null || path !in sending.later) continue
            request("PUT", resolve(url, address), "application/octet-stream", file)
            delivery = delivery.copy(missing = delivery.missing - path)
        }
        return delivery
    }

    /** Read one report from the address in [Delivery.report]. */
    @Throws(IOException::class)
    fun read(address: String): TrackedReport =
        parse(request("GET", checkAddress(address)))?.tracked() ?: throw unreadable()

    /** List the person's own reports, newest first, from [Site.reports] or [TrackedPage.next]. */
    @Throws(IOException::class)
    fun reports(address: String): TrackedPage {
        val url = checkAddress(address)
        val page = parse(request("GET", url))
        val reports = page?.get("reports") as? JsonArray ?: throw unreadable()
        return TrackedPage(reports.map { (it as? JsonObject)?.tracked() ?: throw unreadable() },
            page.text("next")?.let { resolve(url, it).toString() })
    }

    /** Answer the team. The answer is a report too. */
    @Throws(IOException::class)
    fun reply(address: String, answer: Report): Delivery = send(answer, Destination(address, later = true))

    /** Remove a report from its tracker after the person confirms. */
    @Throws(IOException::class)
    fun remove(address: String) {
        request("DELETE", checkAddress(address))
    }

    private fun request(method: String, url: HttpUrl, type: String? = null, body: ByteArray? = null): ByteArray {
        val answer = connection.execute(method, url.toString(), type, body)
        if (answer.status !in 200..299) throw RefusedReport(answer.status, parse(answer.body)?.text("detail"))
        return answer.body
    }

    private fun encode(report: Report, accepts: List<String>): Pair<String, ByteArray> {
        if (report.files.isEmpty() && "text/markdown" in accepts)
            return "text/markdown" to report.markdown.encodeToByteArray()
        if ("application/zip" !in accepts) throw InvalidReport("This site doesn’t accept this kind of report.")
        return "application/zip" to java.io.ByteArrayOutputStream().also { report.writeTo(it) }.toByteArray()
    }
}

private fun unreadable() = IOException("The tracker’s answer can’t be read.")

private fun parse(body: ByteArray): JsonObject? = try {
    JsonParser.parseString(body.decodeToString()) as? JsonObject
} catch (_: JsonParseException) {
    null
}

private fun JsonElement?.text() = this?.takeIf { it.isJsonPrimitive && it.asJsonPrimitive.isString }?.asString
private fun JsonObject.text(name: String) = get(name).text()?.trim()?.takeIf { it.isNotEmpty() }
private fun JsonObject.child(name: String) = get(name) as? JsonObject
private fun JsonObject.flag(name: String) = get(name).let { it != null && it.isJsonPrimitive && it.asBoolean }
private fun JsonObject.list(name: String) = (get(name) as? JsonArray)?.toList()

private fun JsonObject.link(name: String, base: HttpUrl) = try {
    text(name)?.let { resolve(base, it).toString() }
} catch (_: InvalidReport) {
    null
}

private fun readSite(site: JsonObject, base: HttpUrl): Site {
    val options = site.child("send")
    val address = options?.text("url")
    val email = site.text("email")
    if (address == null && email == null) throw InvalidReport("This site doesn’t say where to send feedback.")
    val tracker = site.child("tracker")
    return Site(
        // Hidden characters could make a name read as something else.
        name = site.text("name")?.replace(Regex("""[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]"""), " "),
        visibility = when (site.text("visibility")) {
            "public" -> Visibility.PUBLIC
            "private" -> Visibility.PRIVATE
            else -> null
        },
        privacy = site.link("privacy", base),
        send = address?.let {
            val send = Destination(resolve(base, it).toString(), later = options.flag("later"),
                maxBytes = options.get("maxBytes")?.takeIf { n -> n.isJsonPrimitive && n.asJsonPrimitive.isNumber }
                    ?.asDouble?.toLong()?.takeIf { n -> n > 0 })
            options.list("accepts")?.let { types -> send.copy(accepts = types.mapNotNull { t -> t.text() }) } ?: send
        },
        email = email.takeIf { address == null },
        trackerPage = tracker?.link("page", base),
        reports = tracker?.link("reports", base)
    )
}

private fun JsonObject.tracked(): TrackedReport? {
    return TrackedReport(
        report = text("report") ?: return null,
        received = text("received") ?: return null,
        id = text("id"),
        ref = text("ref"),
        page = text("page"),
        subject = text("subject"),
        status = text("status"),
        needsReply = flag("needsReply"),
        missing = list("missing").orEmpty().mapNotNull { it.text() },
        messages = list("messages").orEmpty().filterIsInstance<JsonObject>().map {
            TrackedMessage(it.text("id"), it.text("time"), it.text("from") == "team", it.text("text"))
        }
    )
}
