// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PeekRampTest {
    @Test
    fun `strength rises with progress from barely felt to moderate`() {
        val levels = (0..100).map { PeekRamp.amplitude(it / 100f) }
        levels.zipWithNext { a, b -> assertTrue("$levels", b >= a) }
        assertTrue(levels.first() < levels.last())
        assertTrue("barely felt: ${levels.first()}", levels.first() in 10..30)
        assertTrue("moderate: ${levels.last()}", levels.last() in 110..170)
        assertEquals(PeekRamp.amplitude(0f), PeekRamp.amplitude(-1f))
        assertEquals(PeekRamp.amplitude(1f), PeekRamp.amplitude(2f))
    }

    @Test
    fun `the waveform is continuous, rising, and fits the duration`() {
        for ((from, duration) in listOf(0f to 864, 0.3f to 447, 0.9f to 37, 0f to 1300)) {
            val (timings, amplitudes) = PeekRamp.waveform(from, duration)
            assertEquals(timings.size, amplitudes.size)
            assertEquals(duration.toLong(), timings.sum())
            // No gaps: every step vibrates.
            assertTrue(amplitudes.all { it > 0 })
            assertTrue(timings.all { it > 0 })
            amplitudes.toList().zipWithNext { a, b -> assertTrue("$from $duration", b >= a) }
            assertEquals(PeekRamp.amplitude(from).toFloat(), amplitudes.first().toFloat(), 2f)
            assertTrue(amplitudes.last() <= PeekRamp.amplitude(1f))
            assertTrue(timings.all { it <= PeekRamp.STEP_MS })
        }
    }

    @Test
    fun `nothing for no time`() {
        assertEquals(0, PeekRamp.waveform(0.5f, 0).first.size)
    }
}
