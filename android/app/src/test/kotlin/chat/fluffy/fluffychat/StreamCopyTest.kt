// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class StreamCopyTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val data = ByteArray(StreamCopy.CHUNK * 3 + 17) { it.toByte() }

    @Test
    fun `a whole file is written and its progress reported`() {
        val target = File(folder.root, "picked/1/movie.mp4")
        val seen = mutableListOf<Long>()
        val done = StreamCopy.copy(ByteArrayInputStream(data), target, { false }) {
            seen.add(it)
        }
        assertTrue(done)
        assertEquals(data.size.toLong(), target.length())
        assertEquals(data.size.toLong(), seen.last())
        assertEquals(seen.sorted(), seen)
    }

    @Test
    fun `a cancelled copy deletes the partial file`() {
        val target = File(folder.root, "picked/2/movie.mp4")
        var chunks = 0
        val done = StreamCopy.copy(
            ByteArrayInputStream(data),
            target,
            { chunks >= 2 },
        ) { chunks++ }
        assertFalse(done)
        assertFalse(target.exists())
    }

    @Test
    fun `a failing read deletes the partial file and is rethrown`() {
        val target = File(folder.root, "picked/3/cloud.mp4")
        val failing = object : InputStream() {
            var reads = 0
            override fun read(): Int = throw IOException("no")
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (reads++ == 1) throw IOException("cloud item not downloaded")
                return ByteArrayInputStream(data).read(b, off, len)
            }
        }
        try {
            StreamCopy.copy(failing, target, { false }) {}
            fail("expected the failure")
        } catch (e: IOException) {
            assertEquals("cloud item not downloaded", e.message)
        }
        assertFalse(target.exists())
    }
}
