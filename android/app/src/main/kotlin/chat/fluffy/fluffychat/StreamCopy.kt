// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import java.io.File
import java.io.InputStream

/**
 * Copies a picked photo or video into the app's cache, in chunks, so it can
 * be stopped and report how far it got. A copy that is cancelled or fails
 * leaves no file behind.
 */
object StreamCopy {
    const val CHUNK = 256 * 1024

    /**
     * Copies [input] to [target]; true when all of it was written. Returns
     * false, with [target] deleted, when [isCancelled] turned true. An I/O
     * failure deletes [target] and is rethrown. [onProgress] hears the bytes
     * written so far after each chunk.
     */
    fun copy(
        input: InputStream,
        target: File,
        isCancelled: () -> Boolean,
        onProgress: (Long) -> Unit,
    ): Boolean {
        target.parentFile?.mkdirs()
        var done = false
        try {
            target.outputStream().use { out ->
                val buffer = ByteArray(CHUNK)
                var written = 0L
                while (true) {
                    if (isCancelled()) return false
                    val read = input.read(buffer)
                    if (read < 0) break
                    out.write(buffer, 0, read)
                    written += read
                    onProgress(written)
                }
            }
            done = true
            return true
        } finally {
            if (!done) target.delete()
        }
    }
}
