// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

/**
 * Who the app's one shared Flutter engine is attached to.
 *
 * The main window and every chat bubble are activities on the same engine,
 * and an engine can be attached to one activity at a time: an activity that
 * is created takes it over, and Flutter detaches the one that held it, whose
 * fragment from then on forwards nothing. Only the holder's own teardown
 * detaches the engine; an activity destroyed after another took the engine
 * over has nothing left to detach. So an activity that comes back to the
 * front without holding the engine must recreate itself to take it back,
 * and nothing else needs to.
 *
 * It comes back to the front in onStart, or, when it stayed started, in
 * onTopResumedActivityChanged alone: a window under an expanded chat bubble
 * is neither paused nor stopped, and when the bubble collapses it gets no
 * onStart or onResume, only that call.
 *
 * An activity reports [attached] once Flutter has attached it (end of
 * onCreate), asks [needsEngine] from onStart and when it becomes the top
 * resumed activity, and reports [destroyed] after its onDestroy.
 *
 * Plain Kotlin on purpose, so that the ordering is unit tested on the JVM.
 */
class EngineOwnership<T : Any> {

    /** The activity the engine is attached to, or null when none is. */
    var owner: T? = null
        private set

    /** [activity] has been created and the engine is attached to it. */
    fun attached(activity: T) {
        owner = activity
    }

    /**
     * [activity] is starting (first time or again) or became the top resumed
     * activity. True when it must recreate itself to take the engine:
     * another activity took it over, or its holder was destroyed and none
     * holds it.
     */
    fun needsEngine(activity: T): Boolean = owner !== activity

    /** [activity] has been destroyed: when it held the engine, none does. */
    fun destroyed(activity: T) {
        if (owner === activity) owner = null
    }
}
