// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import android.util.Size
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * The gallery picker for lib/utils/early_media_picker.dart. image_picker
 * copies every picked item into the cache before it answers, so a large
 * video keeps the composer waiting; this answers with the picked items the
 * moment the system Photo Picker closes, then thumbnails and copies them on
 * request while the composer shows them.
 *
 * `pick` takes an `owner` (the account and chat that opened it), opens the
 * Photo Picker and answers a list of maps with `id`, `uri`, `mimeType`,
 * `name` and `size` (null when unknown), empty when the user leaves it. A
 * pick the activity received while Dart was not waiting (the activity was
 * recreated) waits for `takeLost` with the same `owner`; any other chat
 * asking drops it. Only the main window opens the picker: elsewhere (a chat
 * bubble) `pick` answers `no_activity`. `thumbnail` takes `uri` and
 * `size` and answers a map with `bytes` (JPEG), `width` and `height`, or
 * null. `copy` takes `id`, `uri`, `name` and `size`, reports progress to
 * Dart as `progress` calls (`id`, `copied`, `total`) and answers the path of
 * the copy; `cancel` takes `id` and stops that copy, or deletes a finished
 * one; copies are also deleted at the next start of the app (see
 * [PickedCopies]).
 * A copy that cannot be read (a cloud item that fails to download) answers
 * the error `copy_failed`, a cancelled one `cancelled`.
 */
class MediaPickerBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    // Thumbnails have their own threads: a slow or stuck copy never holds one.
    private val thumbnailWorkers = Executors.newFixedThreadPool(2)
    private val copyWorkers = Executors.newFixedThreadPool(3)
    private val prefs = context.getSharedPreferences("media_picker", Context.MODE_PRIVATE)
    private val copies = PickedCopies(File(context.cacheDir, "picked"))

    /** Set by the engine once its channel exists, for progress reports. */
    var channel: MethodChannel? = null

    init {
        instance = this
        // The bridge is made once per process, so no copy from an earlier
        // run is referred to by anything.
        copyWorkers.execute { copies.deleteAll() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> pick(call.argument<String>("owner"), result)
            // Dropped unless the chat that opened the picker asks.
            "takeLost" -> {
                val lost = lostPick
                lostPick = null
                result.success(
                    if (lost != null && lost.owner == call.argument<String>("owner")) lost.items else null,
                )
            }
            "thumbnail" -> {
                val uri = call.argument<String>("uri")
                val size = call.argument<Int>("size") ?: 512
                if (uri == null) {
                    result.error("bad_args", "uri missing", null)
                    return
                }
                thumbnailWorkers.execute {
                    val thumbnail = try {
                        thumbnail(Uri.parse(uri), size)
                    } catch (e: Exception) {
                        Log.w(TAG, "No thumbnail for a picked item", e)
                        null
                    }
                    main.post { result.success(thumbnail) }
                }
            }
            "copy" -> copy(call, result)
            // Stops a running copy, or deletes a finished one.
            "cancel" -> {
                call.argument<String>("id")?.let { copies.cancel(it) }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun pick(owner: String?, result: MethodChannel.Result) {
        // Only the main window opens it; from a bubble Dart falls back to
        // image_picker, so a pick made there never reaches the main window.
        val activity = EngineHandoff.holder as? MainActivity
        if (activity == null || owner == null) {
            result.error("no_activity", "The gallery cannot open now.", null)
            return
        }
        // An earlier pick nobody is waiting for any more ends as cancelled.
        abandon()
        pendingPick = result
        pendingOwner = owner
        // Kept for a process that dies while the picker is open: the result
        // then reaches a new process that must still know whose it is.
        prefs.edit().putString(OWNER_KEY, owner).apply()
        try {
            activity.launchPhotoPicker()
        } catch (e: Exception) {
            Log.w(TAG, "The Photo Picker did not open", e)
            pendingPick = null
            pendingOwner = null
            prefs.edit().remove(OWNER_KEY).apply()
            result.error("launch_failed", e.javaClass.simpleName, null)
        }
    }

    /** Answers the waiting `pick` as cancelled, when the picker can no longer deliver. */
    fun abandon() {
        val waiting = pendingPick
        pendingPick = null
        pendingOwner = null
        prefs.edit().remove(OWNER_KEY).apply()
        waiting?.success(emptyList<Map<String, Any?>>())
    }

    /** The Photo Picker closed with [uris], empty when the user left it. */
    fun onPicked(uris: List<Uri>) {
        val picked = uris.map { describe(it) }
        val waiting = pendingPick
        val owner = pendingOwner ?: prefs.getString(OWNER_KEY, null)
        pendingPick = null
        pendingOwner = null
        prefs.edit().remove(OWNER_KEY).apply()
        if (waiting != null) {
            waiting.success(picked)
        } else if (picked.isNotEmpty() && owner != null) {
            lostPick = LostPick(owner, picked)
        }
    }

    /** The map `pick` answers for [uri]; also names embedded picker picks. */
    fun describe(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long? = null
        try {
            context.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    name = cursor.getString(0)
                    if (!cursor.isNull(1)) size = cursor.getLong(1)
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "No name for a picked item", e)
        }
        return mapOf(
            "id" to java.util.UUID.randomUUID().toString(),
            "uri" to uri.toString(),
            "mimeType" to context.contentResolver.getType(uri),
            "name" to name,
            "size" to size,
        )
    }

    private fun thumbnail(uri: Uri, size: Int): Map<String, Any?>? {
        val mimeType = context.contentResolver.getType(uri) ?: ""
        var bitmap: Bitmap? = null
        if (Build.VERSION.SDK_INT >= 29) {
            bitmap = try {
                context.contentResolver.loadThumbnail(uri, Size(size, size), null)
            } catch (e: Exception) {
                null
            }
        }
        if (bitmap == null && mimeType.startsWith("video/")) {
            // Reads only the frame's data through the file descriptor.
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(context, uri)
                bitmap = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            } finally {
                retriever.release()
            }
        } else if (bitmap == null) {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            context.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, bounds)
            }
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= size && bounds.outHeight / (sample * 2) >= size) {
                sample *= 2
            }
            context.contentResolver.openInputStream(uri)?.use {
                bitmap = BitmapFactory.decodeStream(
                    it,
                    null,
                    BitmapFactory.Options().apply { inSampleSize = sample },
                )
            }
        }
        val frame = bitmap ?: return null
        val out = ByteArrayOutputStream()
        frame.compress(Bitmap.CompressFormat.JPEG, 85, out)
        val map = mapOf("bytes" to out.toByteArray(), "width" to frame.width, "height" to frame.height)
        frame.recycle()
        return map
    }

    private fun copy(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        val uri = call.argument<String>("uri")
        val name = call.argument<String>("name") ?: "file"
        if (id == null || uri == null) {
            result.error("bad_args", "id or uri missing", null)
            return
        }
        val knownSize = call.argument<Number>("size")?.toLong() ?: -1L
        val target = copies.target(id, name)
        copies.begin(id)
        copyWorkers.execute {
            var reply: () -> Unit = {}
            try {
                val resolver = context.contentResolver
                val total = resolver.openAssetFileDescriptor(Uri.parse(uri), "r")?.use {
                    if (it.length >= 0) it.length else knownSize
                } ?: knownSize
                var lastReport = 0L
                val input = resolver.openInputStream(Uri.parse(uri))
                    ?: throw java.io.FileNotFoundException("No stream for a picked item")
                val finished = input.use {
                    StreamCopy.copy(it, target, { copies.isCancelled(id) }) { copied ->
                        val now = System.currentTimeMillis()
                        if (now - lastReport >= 100) {
                            lastReport = now
                            main.post {
                                channel?.invokeMethod(
                                    "progress",
                                    mapOf("id" to id, "copied" to copied, "total" to total),
                                )
                            }
                        }
                    }
                }
                // A copy cancelled as it ended is deleted here too.
                val kept = copies.finish(id, finished)
                reply = if (kept) {
                    { result.success(target.path) }
                } else {
                    { result.error("cancelled", "The copy was cancelled.", null) }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Unable to copy a picked item", e)
                copies.finish(id, false)
                reply = { result.error("copy_failed", e.javaClass.simpleName, null) }
            }
            main.post { reply() }
        }
    }

    companion object {
        const val CHANNEL_NAME = "chat.fluffy.fluffychat/media_picker"
        private const val TAG = "MediaPicker"
        private const val OWNER_KEY = "owner"

        /** The engine's bridge, which the activity hands the picked items to. */
        var instance: MediaPickerBridge? = null

        /** Dart's waiting `pick` call, answered when the picker closes. */
        private var pendingPick: MethodChannel.Result? = null

        /** The chat that opened the picker, kept with it across recreation. */
        private var pendingOwner: String? = null

        /** A pick that closed while no `pick` call waited, until its chat takes it. */
        private var lostPick: LostPick? = null

        private class LostPick(val owner: String, val items: List<Map<String, Any?>>)
    }
}
