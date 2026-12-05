// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * The copies of picked photos and videos under `cache/picked/<id>/<name>`,
 * and which of them are still being written. A copy lives from `begin` until
 * it is deleted: when the pick is cancelled or removed, once its message is
 * sent, or at the next start of the app, since nothing refers to a copy
 * across processes.
 */
class PickedCopies(val root: File) {
    private val running = ConcurrentHashMap.newKeySet<String>()
    private val cancelled = ConcurrentHashMap.newKeySet<String>()

    /** Where the copy of [id] goes, named [name] made safe as a file name. */
    fun target(id: String, name: String): File = File(File(root, id), safeName(name))

    /** Marks [id]'s copy as running. */
    fun begin(id: String) {
        cancelled.remove(id)
        running.add(id)
    }

    fun isCancelled(id: String): Boolean = cancelled.contains(id)

    /**
     * Ends [id]'s copy, whose bytes were written when [completed]. True when
     * the copy is kept: a copy cancelled at the last moment is deleted too.
     */
    fun finish(id: String, completed: Boolean): Boolean {
        val wasCancelled = cancelled.remove(id)
        running.remove(id)
        if (completed && !wasCancelled) return true
        File(root, id).deleteRecursively()
        return false
    }

    /**
     * Stops [id]'s copy if it is running, which then deletes what it wrote,
     * and else deletes the finished copy at once. Nothing is remembered for
     * an id that has no copy.
     */
    fun cancel(id: String) {
        if (running.contains(id)) {
            cancelled.add(id)
        } else {
            File(root, id).deleteRecursively()
        }
    }

    /** Deletes every copy, for the start of the app. */
    fun deleteAll() {
        root.listFiles()?.forEach { it.deleteRecursively() }
    }

    companion object {
        /** [name] without directories or characters a file name cannot hold; never "." or "..". */
        fun safeName(name: String): String {
            val cleaned = name.substringAfterLast('/')
                .replace(Regex("[\\\\:*?\"<>|]"), "_")
                .trim()
            return if (cleaned.isEmpty() || cleaned.all { it == '.' }) "file" else cleaned
        }
    }
}
