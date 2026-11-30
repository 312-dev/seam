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
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * The gallery picker for lib/utils/early_media_picker.dart. image_picker
 * copies every picked item into the cache before it answers, so a large
 * video keeps the composer waiting; this answers with the picked items the
 * moment the system Photo Picker closes, then thumbnails and copies them on
 * request while the composer shows them.
 *
 * `pick` opens the Photo Picker and answers a list of maps with `id`, `uri`,
 * `mimeType`, `name` and `size` (null when unknown), empty when the user
 * leaves it. A pick the activity received while Dart was not waiting (the
 * activity was recreated) waits for `takeLost`. `thumbnail` takes `uri` and
 * `size` and answers a map with `bytes` (JPEG), `width` and `height`, or
 * null. `copy` takes `id`, `uri`, `name` and `size`, reports progress to
 * Dart as `progress` calls (`id`, `copied`, `total`) and answers the path of
 * the copy; `cancel` takes `id` and stops that copy, deleting what it wrote.
 * A copy that cannot be read (a cloud item that fails to download) answers
 * the error `copy_failed`, a cancelled one `cancelled`.
 */
class MediaPickerBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val workers = Executors.newFixedThreadPool(3)
    private val cancelled = ConcurrentHashMap.newKeySet<String>()

    /** Set by the engine once its channel exists, for progress reports. */
    var channel: MethodChannel? = null

    init {
        instance = this
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> pick(result)
            "takeLost" -> {
                result.success(lostPick)
                lostPick = null
            }
            "thumbnail" -> {
                val uri = call.argument<String>("uri")
                val size = call.argument<Int>("size") ?: 512
                if (uri == null) {
                    result.error("bad_args", "uri missing", null)
                    return
                }
                workers.execute {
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
            "cancel" -> {
                call.argument<String>("id")?.let { cancelled.add(it) }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun pick(result: MethodChannel.Result) {
        val activity = EngineHandoff.holder as? MainActivity
        if (activity == null || pendingPick != null) {
            result.error("no_activity", "The gallery cannot open now.", null)
            return
        }
        pendingPick = result
        activity.launchPhotoPicker()
    }

    /** The Photo Picker closed with [uris], empty when the user left it. */
    fun onPicked(uris: List<Uri>) {
        val picked = uris.map { describe(it) }
        val waiting = pendingPick
        pendingPick = null
        if (waiting != null) waiting.success(picked) else if (picked.isNotEmpty()) lostPick = picked
    }

    private fun describe(uri: Uri): Map<String, Any?> {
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
        val target = File(File(File(context.cacheDir, "picked"), id), safeName(name))
        workers.execute {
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
                    StreamCopy.copy(it, target, { cancelled.contains(id) }) { copied ->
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
                if (!finished) target.parentFile?.deleteRecursively()
                reply = if (finished) {
                    { result.success(target.path) }
                } else {
                    { result.error("cancelled", "The copy was cancelled.", null) }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Unable to copy a picked item", e)
                target.parentFile?.deleteRecursively()
                reply = { result.error("copy_failed", e.javaClass.simpleName, null) }
            } finally {
                cancelled.remove(id)
            }
            main.post { reply() }
        }
    }

    private fun safeName(name: String): String =
        name.substringAfterLast('/').replace(Regex("[\\\\:*?\"<>|]"), "_").ifBlank { "file" }

    companion object {
        const val CHANNEL_NAME = "chat.fluffy.fluffychat/media_picker"
        private const val TAG = "MediaPicker"

        /** The engine's bridge, which the activity hands the picked items to. */
        var instance: MediaPickerBridge? = null

        /** Dart's waiting `pick` call, answered when the picker closes. */
        private var pendingPick: MethodChannel.Result? = null

        /** A pick that closed while no `pick` call waited, until Dart takes it. */
        private var lostPick: List<Map<String, Any?>>? = null
    }
}
