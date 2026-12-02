// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

/**
 * What MainActivity does with an intent around the recreate that takes the
 * shared engine back from a chat bubble (see [EngineOwnership]).
 *
 * An intent that comes through onNewIntent while a bubble holds the engine
 * never reaches Flutter: the activity's fragment no longer forwards it. The
 * activity then recreates itself, and Android launches the recreation with
 * the activity's intent, where the plugins read it once attached, as they
 * read the intent of an activity started cold. Once read, a share or link
 * is put aside so that the next recreation does not bring it again.
 *
 * Plain Kotlin, so the decisions are unit tested on the JVM.
 */
object RetakeIntents {
    private const val SEND = "android.intent.action.SEND"
    private const val SEND_MULTIPLE = "android.intent.action.SEND_MULTIPLE"
    private const val VIEW = "android.intent.action.VIEW"

    /**
     * Whether an intent that reached the activity through onNewIntent must
     * become the activity's intent: Flutter drops it unless the activity
     * holds the engine, and the recreation that takes the engine back is
     * launched with the activity's intent.
     */
    fun keepsForRecreate(holdsEngine: Boolean): Boolean = !holdsEngine

    /**
     * Whether the activity's intent, with [action], has been read once the
     * activity is resumed holding the engine. receive_sharing_intent reads a
     * share or link when it attaches to the activity, which is before. A
     * notification tap is not spent: Dart asks for it after the resume, as
     * the launch details, and skips one it has already opened.
     */
    fun spentOnResume(action: String?): Boolean =
        action == SEND || action == SEND_MULTIPLE || action == VIEW
}
