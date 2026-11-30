// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PeekRiseTest {
    /** When each tick starts, in milliseconds from the start of the rise. */
    private fun starts(ticks: List<PeekRise.Tick>, tickMs: Int): List<Int> {
        var end = 0
        return ticks.map { tick ->
            val start = end + tick.delayMs
            end = start + tickMs
            start
        }
    }

    @Test
    fun `scales rise from about 0_15 to about 0_8`() {
        for (duration in listOf(150, 400, 600, 900)) {
            val ticks = PeekRise.schedule(duration, 12)
            assertTrue("$duration ms has ticks", ticks.size >= 2)
            ticks.zipWithNext { a, b ->
                assertTrue("$duration ms: ${a.scale} < ${b.scale}", a.scale < b.scale)
            }
            assertEquals(0.15f, ticks.first().scale, 0.01f)
            assertTrue("$duration ms ends near 0.8", ticks.last().scale in 0.6f..0.8f)
        }
    }

    @Test
    fun `spacing tightens`() {
        for (duration in listOf(400, 600, 900)) {
            val gaps = starts(PeekRise.schedule(duration, 12), 12).zipWithNext { a, b -> b - a }
            gaps.zipWithNext { a, b -> assertTrue("$duration ms: $gaps", b <= a) }
            assertTrue("$duration ms: $gaps", gaps.last() < gaps.first())
        }
    }

    @Test
    fun `the last tick ends with the duration`() {
        for (duration in listOf(100, 333, 600, 900)) {
            val ticks = PeekRise.schedule(duration, 12)
            assertEquals(duration, ticks.sumOf { it.delayMs + 12 })
            assertTrue(ticks.all { it.delayMs >= 0 })
        }
    }

    @Test
    fun `nothing fits in less than a tick`() {
        assertEquals(emptyList<PeekRise.Tick>(), PeekRise.schedule(11, 12))
        assertEquals(emptyList<PeekRise.Tick>(), PeekRise.schedule(0, 12))
    }

    @Test
    fun `the waveform pulses at rising amplitudes and fits the duration`() {
        val (timings, amplitudes) = PeekRise.waveform(600)
        assertEquals(timings.size, amplitudes.size)
        assertEquals(600L, timings.sum())
        val pulses = amplitudes.filterIndexed { i, _ -> i % 2 == 1 }
        assertTrue(amplitudes.filterIndexed { i, _ -> i % 2 == 0 }.all { it == 0 })
        pulses.zipWithNext { a, b -> assertTrue("$pulses", a < b) }
        assertTrue(pulses.first() in 30..45)
        assertTrue(pulses.last() in 150..205)
    }
}
