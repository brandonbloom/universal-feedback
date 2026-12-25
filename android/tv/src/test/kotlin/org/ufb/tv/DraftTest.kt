package org.ufb.tv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class DraftTest {
    private val picture = byteArrayOf(1, 2, 3)

    @Test fun `retrying sends the identical report until something changes`() {
        val draft = Draft(mapOf("app" to "Little List"), picture, false).apply { message = "Stuck" }
        val first = draft.report()
        draft.message = "Stuck"
        assertSame(first, draft.report())
        draft.message = "Stuck again"
        assertNotEquals(first.id, draft.report().id)
        val second = draft.report()
        draft.includesScreenshot = true
        assertNotEquals(second.id, draft.report().id)
    }

    @Test fun `details list what goes along by name`() {
        assertEquals("App: Corkboard\nOS: Android 14",
            Draft(mapOf("app" to "Corkboard", "playing" to "", "os" to "Android 14"), null, false).details)
    }

    @Test fun `a suggested picture is left out until chosen`() {
        val draft = Draft(emptyMap(), picture, false)
        assertFalse(draft.isReady)
        draft.message = " Hello "
        assertEquals("Hello", draft.report().message)
        assertTrue(draft.report().files.isEmpty())
        draft.includesScreenshot = true
        assertEquals(setOf("attachments/Screenshot.jpg"), draft.report().files.keys)
    }

    @Test fun `a picture is enough, and a missing one is never included`() {
        assertTrue(Draft(emptyMap(), picture, true).isReady)
        val none = Draft(emptyMap(), null, true)
        none.includesScreenshot = true
        assertFalse(none.includesScreenshot)
        assertFalse(none.isReady)
    }

    @Test fun `closing drops a draft that only has the picture it started with`() {
        val draft = Draft(emptyMap(), picture, true)
        assertFalse(draft.isWorthKeeping)
        draft.report()
        assertTrue(draft.isWorthKeeping)
        draft.includesScreenshot = false
        assertFalse(draft.isWorthKeeping)
        draft.message = "Stuck"
        assertTrue(draft.isWorthKeeping)
        assertTrue(Draft(emptyMap(), picture, false).apply { includesScreenshot = true }.isWorthKeeping)
    }
}
