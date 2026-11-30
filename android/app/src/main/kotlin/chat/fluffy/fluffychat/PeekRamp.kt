// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import kotlin.math.min
import kotlin.math.roundToInt

/**
 * The vibration that builds while a firm press in the chat list rises
 * towards its peek (see lib/utils/firm_press.dart): one continuous
 * vibration whose strength follows the press's progress, from barely felt
 * to moderate, ending as the peek's heavy click plays. Only the arithmetic
 * lives here; [EffectHaptics] plays it.
 *
 * It is a single waveform of short steps, every one of them on, each a
 * little stronger than the one before. A vibrator with amplitude control
 * moves from one step's strength to the next without stopping, so there is
 * no gap and nothing to hear as a click, where separate one-shots would
 * each start and stop the motor. The Dart side sends a new waveform only
 * when the press's pace moves the end by more than a little.
 */
object PeekRamp {
    /** The strength, of 255, at the start of the progress: barely felt. */
    const val FIRST_AMPLITUDE = 18

    /** The strength, of 255, as the peek opens: moderate, under the click. */
    const val LAST_AMPLITUDE = 140

    /** How long each step of the waveform lasts. */
    const val STEP_MS = 20

    /** The strength at [progress] (0 to 1): straight from first to last. */
    fun amplitude(progress: Float): Int {
        val p = progress.coerceIn(0f, 1f)
        return (FIRST_AMPLITUDE + (LAST_AMPLITUDE - FIRST_AMPLITUDE) * p).roundToInt()
    }

    /**
     * The waveform from progress [from] to 1 over [durationMs]: step
     * timings that add up to [durationMs], none longer than [STEP_MS], and
     * each step's strength at the progress where it starts. Empty for no
     * time.
     */
    fun waveform(from: Float, durationMs: Int): Pair<LongArray, IntArray> {
        if (durationMs <= 0) return LongArray(0) to IntArray(0)
        val start = from.coerceIn(0f, 1f)
        val timings = mutableListOf<Long>()
        val amplitudes = mutableListOf<Int>()
        var at = 0
        while (at < durationMs) {
            val step = min(STEP_MS, durationMs - at)
            timings += step.toLong()
            amplitudes += amplitude(start + (1 - start) * at / durationMs)
            at += step
        }
        return timings.toLongArray() to amplitudes.toIntArray()
    }
}
