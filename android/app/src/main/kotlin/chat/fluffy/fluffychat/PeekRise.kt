// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import kotlin.math.max
import kotlin.math.roundToInt

/**
 * The haptic that builds while a firm press in the chat list is armed (see
 * lib/utils/firm_press.dart): ticks that grow stronger and closer together
 * over the time left until the peek opens, so that the last one ends as the
 * peek's heavy click plays. Only the arithmetic lives here; [EffectHaptics]
 * plays it.
 */
object PeekRise {
    /** The scale of the first tick, of a composition primitive's 0 to 1. */
    const val FIRST_SCALE = 0.15f

    /** The scale a tick would have at the very end of the rise. */
    const val LAST_SCALE = 0.8f

    /** From the start of one tick to the next at the start of the rise. */
    const val FIRST_GAP_MS = 110

    /** From the start of one tick to the next at the end of the rise. */
    const val LAST_GAP_MS = 35

    /** How long a pulse of the waveform lasts, where there are no primitives. */
    const val PULSE_MS = 10

    /**
     * One tick: its [scale], and the [delayMs] before it, counted from the
     * end of the tick before (or from the start, for the first), as a
     * composition counts them.
     */
    data class Tick(val scale: Float, val delayMs: Int)

    /**
     * The ticks, each [tickMs] long, that fill [durationMs]: their scale
     * rises from [FIRST_SCALE] towards [LAST_SCALE] and the time between
     * them shrinks from [FIRST_GAP_MS] to [LAST_GAP_MS] (never below a
     * tick), both with how far into the rise they fall. The last tick ends
     * with [durationMs]; what is left over waits before the first. Empty
     * when not even one tick fits.
     */
    fun schedule(durationMs: Int, tickMs: Int): List<Tick> {
        if (tickMs <= 0 || durationMs < tickMs) return emptyList()
        val starts = mutableListOf<Int>()
        val scales = mutableListOf<Float>()
        var start = 0
        while (start + tickMs <= durationMs) {
            val progress = start.toFloat() / durationMs
            starts += start
            scales += FIRST_SCALE + (LAST_SCALE - FIRST_SCALE) * progress
            start += max(tickMs, (FIRST_GAP_MS + (LAST_GAP_MS - FIRST_GAP_MS) * progress).roundToInt())
        }
        val slack = durationMs - (starts.last() + tickMs)
        var end = 0
        return starts.mapIndexed { i, at ->
            val shifted = at + slack
            Tick(scales[i], shifted - end).also { end = shifted + tickMs }
        }
    }

    /**
     * The rise as a waveform for a vibrator without primitives but with
     * amplitude control: off and on times in turn, off first, each pulse
     * [PULSE_MS] long at its tick's scale of full strength. The timings add
     * up to [durationMs].
     */
    fun waveform(durationMs: Int): Pair<LongArray, IntArray> {
        val ticks = schedule(durationMs, PULSE_MS)
        val timings = LongArray(ticks.size * 2)
        val amplitudes = IntArray(ticks.size * 2)
        ticks.forEachIndexed { i, tick ->
            timings[2 * i] = tick.delayMs.toLong()
            timings[2 * i + 1] = PULSE_MS.toLong()
            amplitudes[2 * i + 1] = (tick.scale * 255).roundToInt().coerceIn(1, 255)
        }
        return timings to amplitudes
    }
}
