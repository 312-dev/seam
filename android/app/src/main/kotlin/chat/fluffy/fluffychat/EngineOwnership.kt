// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

/**
 * Who the app's one shared Flutter engine is attached to.
 *
 * The main window and every chat bubble are activities on the same engine,
 * and an engine can be attached to one activity at a time: an activity that
 * is created takes it over. Flutter's teardown of an activity detaches the
 * engine whoever it is attached to by then, so an activity destroyed after
 * another has taken the engine over leaves that other one with a frozen
 * surface. This tracks the attachments to say when an activity must take the
 * engine back, by recreating itself.
 *
 * An activity reports [attached] once Flutter has attached it (end of
 * onCreate), [started] and [stopped] from onStart and onStop, and
 * [destroyed] after its onDestroy has run. It recreates itself when
 * [started] says so, and [recreateNow] is called for an owner that is on
 * screen when another activity's destruction detaches it.
 *
 * Plain Kotlin on purpose, so that the ordering is unit tested on the JVM.
 */
class EngineOwnership<T : Any>(private val recreateNow: (T) -> Unit) {

    private enum class Phase { CREATED, STARTED, STOPPED }

    private class Entry(var phase: Phase = Phase.CREATED, var detached: Boolean = false)

    private val entries = LinkedHashMap<T, Entry>()

    /** The activity the engine is attached to, or null when none is. */
    var owner: T? = null
        private set

    /** [activity] has been created and the engine is attached to it. */
    fun attached(activity: T) {
        entries[activity] = Entry()
        owner = activity
    }

    /**
     * [activity] is starting (first time or again). True when it must
     * recreate itself to take the engine: another activity took it over, or
     * a destroyed one detached it.
     */
    fun started(activity: T): Boolean {
        val entry = entries[activity] ?: return false
        entry.phase = Phase.STARTED
        return owner !== activity || entry.detached
    }

    fun stopped(activity: T) {
        entries[activity]?.phase = Phase.STOPPED
    }

    /**
     * [activity] has been destroyed, which detached the engine from
     * whichever activity held it. Its owner, when that is another one, is
     * recreated at once if it is on screen, or on its next start otherwise.
     */
    fun destroyed(activity: T) {
        entries.remove(activity)
        val current = owner
        if (current === activity) {
            owner = null
            return
        }
        val entry = entries[current ?: return] ?: return
        entry.detached = true
        if (entry.phase == Phase.STARTED) recreateNow(current)
    }
}
