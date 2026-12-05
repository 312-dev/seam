// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Sharing into Seam: what another app shares opens in a sheet over that
 * app rather than in the main window.
 *
 * A translucent window in a task of its own, so the app that shared stays
 * on screen behind it, on the app's one shared Flutter engine (see
 * [EngineOwnership]). Dart shows the share page while it is open
 * (`ShareSheet`) and reads what was shared from this activity's intent
 * through receive_sharing_intent. After sending, the window closes at
 * once with a toast saying where the share went.
 */
class ShareSheetActivity : FlutterFragmentActivity() {

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        MainActivity.provideRunningEngine(applicationContext)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // Configured once in MainActivity.provideEngine.
    }

    // The app that shared shows through wherever the sheet does not draw.
    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent

    override fun createFlutterFragment(): FlutterFragment =
        super.createFlutterFragment().apply {
            arguments?.putBoolean("destroy_engine_with_fragment", false)
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        target = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)
        open = this
        // Before super, which hands the share to receive_sharing_intent: Dart
        // must know it goes to the sheet. On a cold start Dart is not
        // listening yet and asks with "pending" instead.
        channel?.invokeMethod("open", target)
        super.onCreate(savedInstanceState)
        EngineHandoff.ownership.attached(this)
    }

    override fun onNewIntent(intent: Intent) {
        target = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)
        channel?.invokeMethod("open", target)
        super.onNewIntent(intent)
    }

    override fun onStart() {
        super.onStart()
        if (EngineHandoff.ownership.needsEngine(this)) recreate()
    }

    override fun onTopResumedActivityChanged(isTopResumedActivity: Boolean) {
        super.onTopResumedActivityChanged(isTopResumedActivity)
        // Back in front without an onStart, as when a chat bubble expanded
        // over this window collapses (see EngineOwnership).
        if (isTopResumedActivity && EngineHandoff.ownership.needsEngine(this)) recreate()
    }

    override fun onDestroy() {
        super.onDestroy()
        EngineHandoff.ownership.destroyed(this)
        if (open === this && !isChangingConfigurations) {
            open = null
            target = null
            channel?.invokeMethod("close", null)
        }
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pending" -> result.success(
                if (open == null) null else mapOf("target" to target),
            )
            // The confirmation is a toast and the window closes at once.
            // An activity left open over the app that shared stays the
            // focused app, so a Back with no focusable window ends in an
            // ANR, and Android's input sink under it takes every touch
            // meant for that app.
            "confirm" -> {
                (call.arguments as? String)?.let {
                    Toast.makeText(applicationContext, it, Toast.LENGTH_SHORT).show()
                }
                finish()
                result.success(null)
            }
            "finish" -> {
                finish()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        const val CHANNEL_NAME = "chat.fluffy.fluffychat/share_sheet"

        /** The share sheet while it is open. */
        private var open: ShareSheetActivity? = null

        /** The conversation a Direct Share picked, as its shortcut ID. */
        private var target: String? = null

        private var channel: MethodChannel? = null

        /** Answers Dart on the share sheet's channel; MainActivity.provideEngine calls it. */
        fun register(engine: FlutterEngine) {
            channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME).apply {
                setMethodCallHandler { call, result ->
                    // With no sheet open there is nothing pending or to do.
                    open?.onCall(call, result) ?: result.success(null)
                }
            }
        }
    }
}
