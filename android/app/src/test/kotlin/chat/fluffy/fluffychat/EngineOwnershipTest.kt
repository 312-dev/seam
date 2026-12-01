// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class EngineOwnershipTest {
    private val recreated = mutableListOf<String>()
    private val ownership = EngineOwnership<String> { recreated.add(it) }

    /** The main window is open and the engine is attached to it. */
    private fun mainOnScreen() {
        ownership.attached("main")
        assertFalse(ownership.started("main"))
    }

    @Test
    fun `a bubble that finishes after the main window resumed does not detach it`() {
        // The order of the 18:10 freeze, from the activity manager's events.
        mainOnScreen()
        ownership.stopped("main")
        ownership.attached("bubble1")
        ownership.started("bubble1")
        ownership.attached("bubble2")
        ownership.started("bubble2")
        ownership.stopped("bubble1")
        // Bubble 2 finishes and is destroyed.
        ownership.stopped("bubble2")
        ownership.destroyed("bubble2")
        assertNull(ownership.owner)
        // The main window resumes before bubble 1 is destroyed: it must
        // take the engine back, which is a recreate.
        assertTrue(ownership.started("main"))
        ownership.destroyed("main")
        ownership.attached("main")
        // Bubble 1's teardown now detaches the engine from the new window.
        ownership.destroyed("bubble1")
        assertSame("main", ownership.owner)
        // Not started yet: it takes the engine back as it starts.
        assertTrue(ownership.started("main"))
    }

    @Test
    fun `an owner on screen is recreated when another activity is destroyed`() {
        mainOnScreen()
        ownership.attached("bubble")
        ownership.started("bubble")
        ownership.stopped("bubble")
        // The main window takes the engine from the collapsed bubble.
        ownership.attached("main2")
        assertFalse(ownership.started("main2"))
        ownership.destroyed("bubble")
        assertEquals(listOf("main2"), recreated)
    }

    @Test
    fun `a stopped owner is recreated when it starts again`() {
        mainOnScreen()
        ownership.attached("bubble")
        ownership.started("bubble")
        ownership.stopped("bubble")
        ownership.attached("main2")
        ownership.started("main2")
        ownership.stopped("main2")
        ownership.destroyed("bubble")
        assertTrue(recreated.isEmpty())
        assertTrue(ownership.started("main2"))
    }

    @Test
    fun `a bubble expanded again takes the engine from the other one`() {
        mainOnScreen()
        ownership.attached("bubble1")
        ownership.started("bubble1")
        ownership.stopped("bubble1")
        ownership.attached("bubble2")
        ownership.started("bubble2")
        ownership.stopped("bubble2")
        // Bubble 1 is expanded again and is not the owner.
        assertTrue(ownership.started("bubble1"))
    }

    @Test
    fun `the owner destroyed on its own leaves nothing to fix`() {
        mainOnScreen()
        ownership.destroyed("main")
        assertNull(ownership.owner)
        assertTrue(recreated.isEmpty())
    }
}
