package org.ufb

import com.google.gson.JsonArray
import com.google.gson.JsonObject
import java.util.UUID

/** A normalized frame point, playback instant or half-open range on selected media. */
data class MediaComment @JvmOverloads constructor(
    val artifactId: UUID,
    val comment: String,
    val x: Double? = null,
    val y: Double? = null,
    val startMs: Long? = null,
    val endMs: Long? = null
) {
    internal fun entry(files: Collection<Artifact>) = JsonObject().apply {
        val kind = files.single { it.id == artifactId }.mediaType.substringBefore('/')
        require(kind in listOf("image", "audio", "video"))
        addProperty("id", UUID.randomUUID().toString())
        addProperty("artifactId", artifactId.toString())
        addProperty("comment", comment.checked(4096))
        if (x != null || y != null) {
            require(kind != "audio" && x != null && y != null && x >= 0 && x < 1 && y >= 0 && y < 1)
            add("region", JsonObject().apply {
                addProperty("x", x)
                addProperty("y", y)
            })
        }
        if (startMs != null || endMs != null) {
            val limit = 9_007_199_254_740_991L
            require(kind != "image" && startMs != null && startMs in 0..limit)
            add("time", JsonObject().apply {
                addProperty("start", "${startMs}ms")
                if (endMs != null) {
                    require(endMs > startMs && endMs <= limit)
                    addProperty("end", "${endMs}ms")
                }
            })
        }
    }
}

internal fun annotationBytes(comments: List<MediaComment>, files: Collection<Artifact>): ByteArray {
    require(comments.size in 1..256)
    val entries = JsonArray()
    for (comment in comments) entries.add(comment.entry(files))
    return JsonObject().apply {
        addProperty(SCHEMA_KEY, MANIFEST_SCHEMA.replace("manifest.schema.json", "annotations.schema.json"))
        add("comments", entries)
    }.toString().encodeToByteArray()
}
