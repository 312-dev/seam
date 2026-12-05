// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PickedCopiesTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val copies get() = PickedCopies(File(folder.root, "picked"))

    private fun write(copies: PickedCopies, id: String, name: String): File {
        val file = copies.target(id, name)
        file.parentFile!!.mkdirs()
        file.writeText("data")
        return file
    }

    @Test
    fun `dot names are not used as file names`() {
        for (name in listOf(".", "..", "...", "", "  ", "a/..", "x/.")) {
            assertEquals(name, "file", PickedCopies.safeName(name))
        }
        assertEquals("movie.mp4", PickedCopies.safeName("dir/movie.mp4"))
        assertEquals("a_b", PickedCopies.safeName("a:b"))
        assertEquals(".hidden", PickedCopies.safeName(".hidden"))
        // The target stays inside the copy's own folder.
        val target = copies.target("1", "..")
        assertEquals("1", target.parentFile!!.name)
        assertEquals("file", target.name)
    }

    @Test
    fun `cancelling a finished copy deletes it and remembers nothing`() {
        val copies = copies
        copies.begin("1")
        val file = write(copies, "1", "a.jpg")
        assertTrue(copies.finish("1", true))
        assertTrue(file.exists())
        copies.cancel("1")
        assertFalse(file.exists())
        assertFalse(copies.isCancelled("1"))
    }

    @Test
    fun `cancelling a running copy flags it and the finish deletes it`() {
        val copies = copies
        copies.begin("2")
        val file = write(copies, "2", "b.mp4")
        copies.cancel("2")
        assertTrue(copies.isCancelled("2"))
        // The copy ended at the same moment: it is deleted anyway.
        assertFalse(copies.finish("2", true))
        assertFalse(file.exists())
        assertFalse(copies.isCancelled("2"))
    }

    @Test
    fun `cancelling an unknown id leaves no flag behind`() {
        val copies = copies
        copies.cancel("nothing")
        assertFalse(copies.isCancelled("nothing"))
        copies.begin("nothing")
        assertFalse(copies.isCancelled("nothing"))
    }

    @Test
    fun `deleteAll removes leftovers`() {
        val copies = copies
        val a = write(copies, "3", "a.jpg")
        val b = write(copies, "4", "b.jpg")
        copies.deleteAll()
        assertFalse(a.exists())
        assertFalse(b.exists())
    }
}
