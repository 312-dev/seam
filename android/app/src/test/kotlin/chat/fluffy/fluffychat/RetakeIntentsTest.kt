// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The intents MainActivity is sent while a chat bubble may hold the shared
 * engine, followed through the recreates that take the engine back. Each
 * must reach Dart exactly once.
 *
 * What reads them is modelled after its source:
 * - Android hands a recreated activity the old one's intent
 *   (ActivityThread.handleRelaunchActivityInner passes r.activity.mIntent).
 * - Flutter attaches the engine to one activity and evicts the one before;
 *   an evicted fragment drops onNewIntent (stillAttachedForEvent).
 * - receive_sharing_intent reads the activity's intent when attached to it,
 *   keeping a share or link as its initial media and sending it to a
 *   listener if there is one, and sends what onNewIntent brings.
 * - flutter_local_notifications hands a tap from onNewIntent to Dart and
 *   makes it the activity's intent; Dart reads the launch details of each
 *   new main activity (BackgroundPush.openRoomFromNotification).
 * - Dart's chat list, the only listener for shares, is not built while the
 *   app shows a bubble; when built it asks for the initial media.
 * The Dart side resets the share plugin once it took a share and skips a
 * launch whose notification it already opened, as ChatList and
 * BackgroundPush do.
 */
class RetakeIntentsTest {

    private data class Sent(val action: String, val tag: String, val shortcut: String? = null)

    private class Phone {
        private val launcher = Sent(MAIN, "launcher")

        /** The main activity's intent, which its recreation is handed. */
        var mainIntent = launcher
        private var instance = 0
        private var main: String? = null
        private var mainStarted = false
        private var bubbles = 0
        private var bubble: String? = null

        /** The activity Flutter has the engine attached to. */
        private var attached: String? = null
        private val recreateNow = mutableListOf<String>()
        private val ownership = EngineOwnership<String> { recreateNow.add(it) }

        // receive_sharing_intent
        private var initialMedia: String? = null
        private var chatListBuilt = false
        private var showingBubble = false

        // MainActivity.pendingShareShortcutId
        var pendingShortcut: String? = null

        private val openedNotifications = mutableSetOf<String>()
        val delivered = mutableListOf<String>()
        val shortcutsTaken = mutableListOf<String?>()

        private fun holdsEngine() = main != null && ownership.owner == main

        private fun rememberShareTarget(intent: Sent) {
            if (intent.action == SEND || intent.action == SEND_MULTIPLE) pendingShortcut = intent.shortcut
        }

        private fun share(tag: String) {
            delivered += tag
            shortcutsTaken += pendingShortcut
            pendingShortcut = null
            initialMedia = null // ReceiveSharingIntent.reset()
        }

        private fun pluginsAttach(intent: Sent) {
            if (intent.action in setOf(SEND, SEND_MULTIPLE, VIEW)) {
                initialMedia = intent.tag
                if (chatListBuilt) share(intent.tag)
            }
        }

        private fun createMain() {
            instance += 1
            val name = "main$instance"
            main = name
            rememberShareTarget(mainIntent)
            attached = name // evicts whoever held the engine
            ownership.attached(name)
            pluginsAttach(mainIntent)
        }

        private fun resumeMain(newInstance: Boolean) {
            showingBubble = false // leaveBubble
            if (!holdsEngine()) return
            if (!chatListBuilt) {
                chatListBuilt = true
                initialMedia?.let { share(it) }
            }
            if (newInstance && mainIntent.action == SELECT_NOTIFICATION &&
                openedNotifications.add(mainIntent.tag)
            ) {
                delivered += mainIntent.tag
            }
            if (RetakeIntents.spentOnResume(mainIntent.action)) mainIntent = launcher
        }

        /** onStart, then onResume, of the main activity brought to the front. */
        private fun startMain() {
            mainStarted = true
            val retake = ownership.started(main!!)
            // recreate() only posts the relaunch: onResume runs first.
            resumeMain(newInstance = false)
            if (retake) recreateMain()
        }

        private fun recreateMain() {
            val old = main!!
            if (attached == old) attached = null
            ownership.destroyed(old)
            createMain()
            if (mainStarted) {
                ownership.started(main!!)
                resumeMain(newInstance = true)
            }
        }

        fun launch() {
            createMain()
            mainStarted = true
            ownership.started(main!!)
            resumeMain(newInstance = true)
        }

        fun goHome() {
            mainStarted = false
            ownership.stopped(main!!)
        }

        /** A bubble expanded from the shade, then collapsed. */
        fun openAndCollapseBubble() {
            bubbles += 1
            val name = "bubble$bubbles"
            bubble = name
            attached = name
            ownership.attached(name)
            ownership.started(name)
            showingBubble = true
            chatListBuilt = false
            ownership.stopped(name)
        }

        /** NOTIF_CANCEL removes the collapsed bubble. */
        fun bubbleRemoved() {
            val name = bubble ?: return
            bubble = null
            if (attached == name) attached = null
            ownership.destroyed(name)
            val pending = recreateNow.toList()
            recreateNow.clear()
            if (main in pending && mainStarted) recreateMain()
        }

        fun backFromLauncher() = startMain()

        /** The main activity, in the background, is sent [intent]. */
        fun send(intent: Sent) {
            rememberShareTarget(intent)
            if (RetakeIntents.keepsForRecreate(holdsEngine())) mainIntent = intent
            if (attached == main) {
                when (intent.action) {
                    SEND, SEND_MULTIPLE, VIEW -> if (chatListBuilt) share(intent.tag)
                    SELECT_NOTIFICATION -> {
                        openedNotifications.add(intent.tag)
                        delivered += intent.tag
                        mainIntent = intent
                    }
                }
            }
            startMain()
        }
    }

    private fun follow(intent: Sent, withBubble: Boolean): Phone {
        val phone = Phone()
        phone.launch()
        phone.goHome()
        if (withBubble) phone.openAndCollapseBubble()
        phone.send(intent)
        // leaveBubble cancels the bubble's notification.
        phone.bubbleRemoved()
        // Two more rounds of a bubble taking the engine and giving it back.
        repeat(2) {
            phone.goHome()
            phone.openAndCollapseBubble()
            phone.backFromLauncher()
            phone.bubbleRemoved()
        }
        return phone
    }

    private val intents = listOf(
        Sent(SEND, "shared text"),
        Sent(SEND, "shared link"),
        Sent(SEND_MULTIPLE, "shared files"),
        Sent(SEND, "direct share", shortcut = "contact_7"),
        Sent(VIEW, "matrix.to link"),
        Sent(SELECT_NOTIFICATION, "notification tap"),
    )

    @Test
    fun `each intent reaches Dart once while a bubble holds the engine`() {
        for (intent in intents) {
            val phone = follow(intent, withBubble = true)
            assertEquals(intent.tag, listOf(intent.tag), phone.delivered)
        }
    }

    @Test
    fun `each intent reaches Dart once when the main window holds the engine`() {
        for (intent in intents) {
            val phone = follow(intent, withBubble = false)
            assertEquals(intent.tag, listOf(intent.tag), phone.delivered)
        }
    }

    @Test
    fun `a Direct Share's chat is taken once, whoever holds the engine`() {
        for (withBubble in listOf(true, false)) {
            val phone = follow(Sent(SEND, "direct share", shortcut = "contact_7"), withBubble)
            assertEquals("bubble=$withBubble", listOf<String?>("contact_7"), phone.shortcutsTaken)
            assertNull(phone.pendingShortcut)
        }
    }

    @Test
    fun `an intent sent while the window holds the engine stays its own`() {
        assertEquals(false, RetakeIntents.keepsForRecreate(holdsEngine = true))
        assertEquals(true, RetakeIntents.keepsForRecreate(holdsEngine = false))
    }

    @Test
    fun `a share or link is spent once read, a notification tap is not`() {
        for (action in listOf(SEND, SEND_MULTIPLE, VIEW)) {
            assertEquals(action, true, RetakeIntents.spentOnResume(action))
        }
        // Its launch details are read by Dart after the window resumed.
        assertEquals(false, RetakeIntents.spentOnResume(SELECT_NOTIFICATION))
        assertEquals(false, RetakeIntents.spentOnResume(MAIN))
        assertEquals(false, RetakeIntents.spentOnResume(null))
    }

    private companion object {
        const val MAIN = "android.intent.action.MAIN"
        const val SEND = "android.intent.action.SEND"
        const val SEND_MULTIPLE = "android.intent.action.SEND_MULTIPLE"
        const val VIEW = "android.intent.action.VIEW"
        const val SELECT_NOTIFICATION = "SELECT_NOTIFICATION"
    }
}
