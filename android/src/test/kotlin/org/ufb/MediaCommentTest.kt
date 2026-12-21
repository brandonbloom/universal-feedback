package org.ufb

import org.junit.Assert.*
import org.junit.Test

class MediaCommentTest {
    @Test fun reviewResolvesMediaAndLeavesDraftAlone() {
        val draft = Draft("Check the frame")
        val id = draft.attach("clip.mp4", "video/mp4", byteArrayOf(1))
        val note = MediaComment(id, "Here", 0.0, 0.5, 0, 250)
        val report = draft.review(listOf(note))
        val file = report.artifacts.last()
        assertEquals("annotations", file.profile)
        val entry = com.google.gson.JsonParser.parseString(report.open(file.id).readBytes().decodeToString()).asJsonObject
            .getAsJsonArray("comments")[0].asJsonObject
        assertEquals("250ms", entry.getAsJsonObject("time").get("end").asString)
        assertEquals(id.toString(), entry.get("artifactId").asString)
        assertEquals(1, draft.review().artifacts.size)
        for (bad in listOf(note.copy(endMs = 0), note.copy(x = 1.0), note.copy(comment = " "))) {
            assertThrows(IllegalArgumentException::class.java) { draft.review(listOf(bad)) }
        }
        draft.remove(id)
        assertThrows(NoSuchElementException::class.java) { draft.review(listOf(note)) }
    }
}
