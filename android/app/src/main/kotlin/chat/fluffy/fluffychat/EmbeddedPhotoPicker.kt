// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ext.SdkExtensions
import android.provider.MediaStore
import android.util.Log
import android.view.View
import android.widget.photopicker.EmbeddedPhotoPickerFeatureInfo
import android.widget.photopicker.EmbeddedPhotoPickerProviderFactory
import android.widget.photopicker.EmbeddedPhotoPickerSession
import androidx.photopicker.embedded.EmbeddedPhotoPickerView
import androidx.photopicker.embedded.ExperimentalPhotoPickerApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import io.flutter.plugin.platform.PlatformViewRegistry
import java.util.concurrent.Executors

/**
 * The system's Embedded Photo Picker in the attachment panel, for
 * lib/utils/embedded_photo_picker.dart: a platform view
 * ([EmbeddedPhotoPicker.VIEW_TYPE]) that shows the newest photos and videos
 * inside the app. It runs in the photo picker's own process and hands the
 * app a URI grant for each item the user picks, so the app needs no
 * READ_MEDIA_* permission. Picked items are copied and thumbnailed by
 * [MediaPickerBridge], as a gallery pick is.
 *
 * The [EmbeddedPhotoPicker.CHANNEL_NAME] channel answers `isSupported`:
 * Android 14 or newer with SDK extension 15, the first to have the
 * embedded picker. Each view talks on `<CHANNEL_NAME>/<view id>`; see the
 * Dart side for its calls.
 */
object EmbeddedPhotoPicker {
    const val VIEW_TYPE = "chat.fluffy.fluffychat/embedded_photo_picker"
    const val CHANNEL_NAME = VIEW_TYPE
    private const val REQUIRED_EXTENSION = 15

    /**
     * Android 14 counts too: its SDK extension level comes with Google Play
     * system updates, so an Android 14 phone that has extension 15 has the
     * picker.
     */
    fun isSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            SdkExtensions.getExtensionVersion(Build.VERSION_CODES.UPSIDE_DOWN_CAKE) >=
            REQUIRED_EXTENSION

    fun register(
        messenger: BinaryMessenger,
        registry: PlatformViewRegistry,
        bridge: MediaPickerBridge,
    ) {
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "isSupported" -> result.success(isSupported())
                else -> result.notImplemented()
            }
        }
        registry.registerViewFactory(VIEW_TYPE, Factory(messenger, bridge))
    }

    private class Factory(
        private val messenger: BinaryMessenger,
        private val bridge: MediaPickerBridge,
    ) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        @SuppressLint("NewApi")
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
            @Suppress("UNCHECKED_CAST")
            val params = args as? Map<String, Any?> ?: emptyMap()
            check(isSupported()) { "The embedded photo picker needs SDK extension $REQUIRED_EXTENSION" }
            return PickerView(context, MethodChannel(messenger, "$CHANNEL_NAME/$viewId"), bridge, params)
        }
    }

    @SuppressLint("NewApi")
    @OptIn(ExperimentalPhotoPickerApi::class)
    private class PickerView(
        context: Context,
        private val channel: MethodChannel,
        private val bridge: MediaPickerBridge,
        params: Map<String, Any?>,
    ) : PlatformView, MethodChannel.MethodCallHandler {
        private val main = Handler(Looper.getMainLooper())
        // Naming a picked item queries its provider: off the main thread.
        private val describer = Executors.newSingleThreadExecutor()
        private var session: EmbeddedPhotoPickerSession? = null
        private var disposed = false

        private val view = EmbeddedPhotoPickerView(context).apply {
            setProvider(EmbeddedPhotoPickerProviderFactory.create(context))
            addEmbeddedPhotoPickerStateChangeListener(
                object : EmbeddedPhotoPickerView.EmbeddedPhotoPickerStateChangeListener {
                    override fun onSessionOpened(newSession: EmbeddedPhotoPickerSession) {
                        session = newSession
                    }

                    override fun onSessionError(throwable: Throwable) {
                        Log.w(TAG, "The embedded photo picker failed", throwable)
                        send("error", throwable.message ?: throwable.javaClass.simpleName)
                    }

                    override fun onUriPermissionGranted(uris: List<Uri>) {
                        describer.execute {
                            val items = uris.map { uri ->
                                bridge.describe(uri) + ("key" to uri.toString())
                            }
                            main.post { send("granted", items) }
                        }
                    }

                    override fun onUriPermissionRevoked(uris: List<Uri>) {
                        // After any grant still being named, so Dart sees them in order.
                        describer.execute {
                            main.post { send("revoked", uris.map(Uri::toString)) }
                        }
                    }

                    override fun onSelectionComplete() {
                        send("selectionComplete", null)
                    }
                },
            )
        }

        init {
            // The view opens its session (with the feature info) at its size
            // when its posted open runs, and drops any resize until the
            // session is open: opened before the first layout, the picker
            // stays 0x0 and never draws. So the info goes in once the view
            // has its size.
            val info = featureInfo(params)
            if (view.width > 0 && view.height > 0) {
                view.setEmbeddedPhotoPickerFeatureInfo(info)
            } else {
                view.addOnLayoutChangeListener(
                    object : View.OnLayoutChangeListener {
                        override fun onLayoutChange(
                            v: View,
                            left: Int,
                            top: Int,
                            right: Int,
                            bottom: Int,
                            oldLeft: Int,
                            oldTop: Int,
                            oldRight: Int,
                            oldBottom: Int,
                        ) {
                            if (right - left <= 0 || bottom - top <= 0) return
                            v.removeOnLayoutChangeListener(this)
                            view.setEmbeddedPhotoPickerFeatureInfo(info)
                        }
                    },
                )
            }
        }

        init {
            channel.setMethodCallHandler(this)
        }

        private fun featureInfo(params: Map<String, Any?>): EmbeddedPhotoPickerFeatureInfo {
            val builder = EmbeddedPhotoPickerFeatureInfo.Builder()
                .setMimeTypes(listOf("image/*", "video/*"))
                .setMaxSelectionLimit(MediaStore.getPickImagesMaxLimit())
                .setOrderedSelection(true)
                .setThemeNightMode(
                    if (params["dark"] == true) {
                        Configuration.UI_MODE_NIGHT_YES
                    } else {
                        Configuration.UI_MODE_NIGHT_NO
                    },
                )
            (params["preselected"] as? List<*>)?.filterIsInstance<String>()?.let { keys ->
                builder.setPreSelectedUris(keys.map(Uri::parse))
            }
            (params["accent"] as? Number)?.let { argb ->
                // The picker refuses a colour it cannot draw its checks in
                // (too light or too dark); it then keeps its own.
                try {
                    builder.setAccentColor(Color.pack(argb.toInt()))
                } catch (e: IllegalArgumentException) {
                    Log.i(TAG, "The picker keeps its own accent: ${e.message}")
                }
            }
            return builder.build()
        }

        private fun send(method: String, arguments: Any?) {
            if (!disposed) channel.invokeMethod(method, arguments)
        }

        override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
            when (call.method) {
                "deselect" -> {
                    val keys = call.arguments as? List<*> ?: emptyList<Any>()
                    session?.requestRevokeUriPermission(
                        keys.filterIsInstance<String>().map(Uri::parse),
                    )
                    result.success(null)
                }
                "setExpanded" -> {
                    session?.notifyPhotoPickerExpanded(call.arguments == true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        override fun getView(): View = view

        override fun dispose() {
            disposed = true
            channel.setMethodCallHandler(null)
            session?.close()
            session = null
            describer.shutdown()
        }
    }

    private const val TAG = "EmbeddedPhotoPicker"
}
