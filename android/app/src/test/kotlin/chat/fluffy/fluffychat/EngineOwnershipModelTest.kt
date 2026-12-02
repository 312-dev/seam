// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [EngineOwnership] against Flutter's own rules for one engine shared by
 * several FlutterFragmentActivity windows, as engine 89c39edfdf has them:
 *
 * - FlutterEngineConnectionRegistry.attachToActivity first calls
 *   detachFromFlutterEngine() on the activity attached so far: its delegate
 *   runs onDestroyView and onDetach, detaches the registry and is no longer
 *   isAttached.
 * - FlutterActivityAndFragmentDelegate.onDetach returns at once when the
 *   delegate is not isAttached, and FlutterFragment.onDestroyView skips the
 *   delegate (stillAttachedForEvent). So only an attached delegate's
 *   teardown touches the engine, and the only attached one is the holder.
 */
class EngineOwnershipModelTest {

    /** Which window the engine draws into, by Flutter's rules above. */
    private class Flutter {
        var attached: String? = null
            private set
        private val delegateAttached = mutableMapOf<String, Boolean>()

        fun create(activity: String) {
            attached?.let { delegateAttached[it] = false } // evicted
            attached = activity
            delegateAttached[activity] = true
        }

        fun destroy(activity: String) {
            if (delegateAttached.remove(activity) == true) attached = null
        }
    }

    /** Activities reporting to [EngineOwnership] as MainActivity and BubbleActivity do. */
    private class Phone {
        val flutter = Flutter()
        val ownership = EngineOwnership<String>()

        /** Started activities, the one in front last. */
        val started = mutableListOf<String>()

        /** Recreates asked for although Flutter had the activity attached. */
        val needless = mutableListOf<String>()

        fun create(activity: String) {
            flutter.create(activity) // super.onCreate attaches the fragment
            ownership.attached(activity)
        }

        /** onStart; the activity is then the top resumed one, and holds the engine. */
        fun start(activity: String) {
            started.remove(activity)
            started.add(activity)
            retakeIfNeeded(activity)
        }

        fun stop(activity: String) = leaveFront { started.remove(activity) }

        fun destroy(activity: String) = leaveFront { tearDown(activity) }

        /**
         * Runs [change]; when it takes the front away, the activity left in
         * front, which stayed started, becomes the top resumed one again
         * with no onStart, as the main window does when a chat bubble
         * expanded over it collapses.
         */
        private fun leaveFront(change: () -> Unit) {
            val before = front
            change()
            front?.let { if (it != before) topResumed(it) }
        }

        /** onTopResumedActivityChanged(true). */
        private fun topResumed(activity: String) = retakeIfNeeded(activity)

        private fun retakeIfNeeded(activity: String) {
            if (ownership.needsEngine(activity)) {
                if (flutter.attached == activity) needless.add(activity)
                recreate(activity)
            }
        }

        private fun tearDown(activity: String) {
            started.remove(activity)
            flutter.destroy(activity) // super.onDestroy tears the fragment down
            ownership.destroyed(activity)
        }

        private fun recreate(activity: String) {
            val position = started.indexOf(activity)
            tearDown(activity)
            create(activity)
            if (position >= 0) started.add(position.coerceAtMost(started.size), activity)
        }

        val front get() = started.lastOrNull()
    }

    @Test
    fun `after the lockup order the main window in front draws the engine`() {
        val phone = Phone()
        // Seam in the background, then a bubble expanded and collapsed.
        phone.create("main"); phone.start("main"); phone.stop("main")
        phone.create("bubble"); phone.start("bubble"); phone.stop("bubble")
        // The launcher brings the main window back: it takes the engine.
        phone.start("main")
        // NOTIF_CANCEL removes the bubble.
        phone.destroy("bubble")
        assertEquals("main", phone.flutter.attached)
        assertEquals("main", phone.ownership.owner)
        // The bubble's teardown detached nothing: no second recreate.
        assertEquals(emptyList<String>(), phone.needless)
    }

    @Test
    fun `a bubble expanded over the open window and collapsed hands the engine back`() {
        val phone = Phone()
        // Seam in front; the bubble expands over it, which stays started.
        phone.create("main"); phone.start("main")
        phone.create("bubble"); phone.start("bubble")
        assertEquals("bubble", phone.flutter.attached)
        assertEquals(listOf("main", "bubble"), phone.started)
        // Collapsed: the window is in front again with no onStart.
        phone.stop("bubble")
        assertEquals("main", phone.front)
        assertEquals("main", phone.flutter.attached)
        assertEquals("main", phone.ownership.owner)
        assertEquals(emptyList<String>(), phone.needless)
    }

    private sealed interface Step { val activity: String }
    private data class Create(override val activity: String) : Step
    private data class Start(override val activity: String) : Step
    private data class Stop(override val activity: String) : Step
    private data class Destroy(override val activity: String) : Step

    @Test
    fun `the share sheet opened while a bubble holds the engine hands it back`() {
        val phone = Phone()
        phone.create("main"); phone.start("main"); phone.stop("main")
        phone.create("bubble"); phone.start("bubble"); phone.stop("bubble")
        // Sharing from another app: the sheet takes the engine.
        phone.create("share"); phone.start("share")
        assertEquals("share", phone.flutter.attached)
        // Sent: the sheet's window closes.
        phone.stop("share"); phone.destroy("share")
        // The bubble expanded again, then the main window: each takes it.
        phone.start("bubble")
        assertEquals("bubble", phone.flutter.attached)
        phone.stop("bubble")
        phone.start("main")
        assertEquals("main", phone.flutter.attached)
        assertEquals(emptyList<String>(), phone.needless)
    }

    /**
     * Every order of creating, starting, stopping and destroying the main
     * window and two bubbles, up to ten steps, with one bubble expanded at a
     * time. The main window may stay started under an expanded bubble.
     */
    @Test
    fun `no order of two bubbles recreates needlessly or leaves the window in front detached`() =
        exhaust(listOf("main", "b1", "b2"))

    /** The same with a bubble and the share sheet, which opens over another app. */
    @Test
    fun `no order of a bubble and the share sheet recreates needlessly or leaves the window in front detached`() =
        exhaust(listOf("main", "bubble", "share"))

    private fun exhaust(names: List<String>) {
        var orders = 0
        val needless = mutableListOf<String>()
        val unexplained = mutableListOf<String>()
        fun explore(steps: List<Step>, alive: Set<String>, left: Int) {
            val phone = Phone()
            for (step in steps) when (step) {
                is Create -> phone.create(step.activity)
                is Start -> phone.start(step.activity)
                is Stop -> phone.stop(step.activity)
                is Destroy -> phone.destroy(step.activity)
            }
            orders++
            if (phone.needless.isNotEmpty()) needless += "$steps ${phone.needless}"
            val last = steps.lastOrNull()
            val front = phone.front
            // Right after a create, the activity starts at once; checked then.
            if (last !is Create && front != null && phone.flutter.attached != front) {
                unexplained += "$steps front=$front"
            }
            if (left == 0) return
            if (last is Create) {
                explore(steps + Start(last.activity), alive, left - 1)
                return
            }
            for (name in names) {
                val bubbleOpen = phone.started.any { it != "main" }
                val nexts = when {
                    name !in alive -> listOf(Create(name))
                    name in phone.started -> listOf(Stop(name))
                    else -> listOf(Start(name), Destroy(name))
                }
                for (next in nexts) {
                    if (name != "main" && bubbleOpen && (next is Create || next is Start)) continue
                    explore(
                        steps + next,
                        when (next) {
                            is Create -> alive + name
                            is Destroy -> alive - name
                            else -> alive
                        },
                        left - 1,
                    )
                }
            }
        }
        explore(emptyList(), emptySet(), 10)
        assertTrue("orders explored: $orders", orders > 1000)
        assertEquals(emptyList<String>(), needless.take(3))
        assertEquals(emptyList<String>(), unexplained.take(3))
    }
}
