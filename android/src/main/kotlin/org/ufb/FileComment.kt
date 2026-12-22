package org.ufb

import com.google.gson.GsonBuilder
import com.google.gson.JsonArray
import com.google.gson.JsonObject

/**
 * A comment on a picture, video or recording in a report. Put the encoded comments in the
 * report's files under [PATH].
 *
 * @property file The path of the file in the report.
 * @property x A place as a fraction of the picture as it is displayed, from the left. Set both
 * [x] and [y], or neither for the whole picture.
 * @property y The same, from the top.
 * @property startMs Milliseconds from the beginning of a recording. Null for all of it.
 * @property endMs Just after the last commented millisecond. Null for a single moment.
 */
data class FileComment @JvmOverloads constructor(
    val file: String,
    val comment: String,
    val x: Double? = null,
    val y: Double? = null,
    val startMs: Long? = null,
    val endMs: Long? = null
) {
    init {
        if (comment.isBlank() || comment.codePointCount(0, comment.length) > 4096)
            throw InvalidReport("Write a comment of up to 4,096 characters.")
        if ((x == null) != (y == null) || listOfNotNull(x, y).any { !(it >= 0 && it < 1) })
            throw InvalidReport("A comment’s place must be inside the picture.")
        if ((startMs ?: 0) < 0 || endMs != null && (startMs == null || endMs <= startMs))
            throw InvalidReport("A comment’s time must end after it starts.")
    }

    companion object {
        /** Where a report keeps its comments. */
        const val PATH = "data/annotations.json"

        /** Return the contents of [PATH]. */
        @JvmStatic
        fun encode(comments: List<FileComment>): ByteArray {
            val list = JsonArray()
            for (item in comments) list.add(JsonObject().apply {
                addProperty("file", item.file)
                addProperty("comment", item.comment)
                if (item.x != null) add("region", JsonObject().apply {
                    addProperty("x", item.x)
                    addProperty("y", item.y)
                })
                if (item.startMs != null) add("time", JsonObject().apply {
                    addProperty("start", "${item.startMs}ms")
                    if (item.endMs != null) addProperty("end", "${item.endMs}ms")
                })
            })
            return GsonBuilder().setPrettyPrinting().disableHtmlEscaping().create()
                .toJson(JsonObject().apply { add("comments", list) }).encodeToByteArray()
        }
    }
}
