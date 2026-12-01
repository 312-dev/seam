package chat.fluffy.fluffychat

import chat.fluffy.fluffychat.SendingServiceGate.Step
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SendingServiceGateTest {
    private fun notice(files: Int, done: Int = 0) =
        SendingNotice("Sending $files files", "Sending files", files, done, "/rooms/!a")

    @Test
    fun firstShowStartsAndLaterOnesUpdate() {
        val gate = SendingServiceGate()
        assertEquals(Step.START, gate.show(notice(2)))
        assertTrue(gate.started())
        assertEquals(Step.UPDATE, gate.show(notice(2, 1)))
        assertEquals(notice(2, 1), gate.wanted)
        assertEquals(Step.STOP, gate.hide())
        assertNull(gate.wanted)
    }

    @Test
    fun showsWhileStartingWaitForTheServiceAndItPostsTheNewest() {
        val gate = SendingServiceGate()
        assertEquals(Step.START, gate.show(notice(1)))
        assertEquals(Step.NONE, gate.show(notice(3)))
        assertTrue(gate.started())
        assertEquals(notice(3), gate.wanted)
    }

    @Test
    fun aHideBeforeTheServiceIsUpStopsItOnlyOnceInTheForeground() {
        val gate = SendingServiceGate()
        assertEquals(Step.START, gate.show(notice(1)))
        // Stopping now would crash the app: the service has not called
        // startForeground yet.
        assertEquals(Step.NONE, gate.hide())
        assertNull(gate.wanted)
        assertEquals(notice(1), gate.last)
        assertFalse(gate.started())
        // Stopped: the next send starts it again.
        assertEquals(Step.START, gate.show(notice(1)))
    }

    @Test
    fun aSendThatComesBackBeforeTheServiceIsUpKeepsIt() {
        val gate = SendingServiceGate()
        gate.show(notice(1))
        gate.hide()
        assertEquals(Step.NONE, gate.show(notice(2)))
        assertTrue(gate.started())
        assertEquals(Step.STOP, gate.hide())
    }

    @Test
    fun aRefusedStartIsTriedAgainOnTheNextShow() {
        val gate = SendingServiceGate()
        assertEquals(Step.START, gate.show(notice(2)))
        gate.failed()
        assertEquals(Step.START, gate.show(notice(2, 1)))
        assertTrue(gate.started())
        assertEquals(Step.STOP, gate.hide())
    }

    @Test
    fun aHideWithNothingRunningDoesNothing() {
        val gate = SendingServiceGate()
        assertEquals(Step.NONE, gate.hide())
        gate.show(notice(1))
        gate.failed()
        assertEquals(Step.NONE, gate.hide())
    }

    @Test
    fun aServiceTheSystemStoppedIsStartedAgainByTheNextShow() {
        val gate = SendingServiceGate()
        gate.show(notice(1))
        gate.started()
        gate.ended()
        assertEquals(Step.START, gate.show(notice(1, 0)))
        // An old instance going away during the new start changes nothing.
        gate.ended()
        assertTrue(gate.started())
        assertEquals(Step.UPDATE, gate.show(notice(1, 1)))
    }
}
