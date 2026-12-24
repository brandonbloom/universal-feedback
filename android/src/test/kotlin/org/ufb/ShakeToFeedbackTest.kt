package org.ufb

import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Test

class ShakeToFeedbackTest {
    /** Counts shakes while the phone lies flat and [move] pushes it sideways, or up and down. */
    private fun count(seconds: Double, upright: Boolean = false, hertz: Int = 50, move: (Double) -> Double): Int {
        val shakes = Shakes()
        return (0..(seconds * hertz).toInt()).count { i ->
            val t = i.toDouble() / hertz
            val push = move(t).toFloat()
            shakes.add(t * 1000, if (upright) 0f else push, 0f, 9.8f + if (upright) push else 0f)
        }
    }

    private fun wave(force: Double, hertz: Double) = { t: Double -> force * sin(2 * PI * hertz * t) }

    /** A runner lands for a third of each stride and falls freely for the rest. */
    private fun stride(t: Double) = if (t % 1 < 0.35) 28.6 * sin(PI * (t % 1) / 0.35) else -9.8

    @Test fun recognizesOneShakeHoweverLongItLasts() {
        for (rate in listOf(20, 60, 200)) for (speed in listOf(3.0, 4.0, 6.0))
            assertEquals("$speed at $rate", 1, count(4.0, hertz = rate, move = wave(25.0, speed)))
        assertEquals(1, count(4.0, upright = true, move = wave(25.0, 4.0)))
    }

    @Test fun recognizesASecondShakeAfterAPause() {
        val shake = wave(25.0, 4.0)
        assertEquals(2, count(5.0) { if (it % 3 < 1.2) shake(it) else 0.0 })
    }

    @Test fun ignoresOrdinaryMovement() {
        assertEquals("still", 0, count(5.0) { 0.0 })
        assertEquals("gentle", 0, count(5.0, move = wave(9.0, 4.0)))
        assertEquals("slow", 0, count(5.0, move = wave(20.0, 1.0)))
        for (start in listOf(0.0, 0.1, 0.2, 0.3, 0.5, 0.7, 0.9))
            assertEquals("running from $start", 0, count(10.0, upright = true) { stride(it * 2.8 + start) })
        assertEquals("one jolt", 0, count(5.0) { if (it in 1.0..1.2) 40.0 else 0.0 })
        assertEquals("put down hard", 0, count(3.0, upright = true, hertz = 200) {
            if (it < 1) 0.0 else 60 * exp(-(it - 1) * 20) * sin(2 * PI * 40 * (it - 1))
        })
    }

    @Test fun startsAgainAfterAGap() {
        val shakes = Shakes()
        assertEquals(false, listOf(0.0, 600.0, 1200.0, 1800.0, 2400.0, 3000.0).any {
            shakes.add(it, if (it % 1200 == 0.0) 40f else -40f, 0f, 9.8f)
        })
    }
}
