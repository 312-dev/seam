// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.MotionEvent
import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Shows one conversation inside an Android chat bubble.
 *
 * It runs on the app's single shared Flutter engine, so the bubble and the
 * main window share one Matrix client and database. An engine can only be
 * attached to one activity at a time, so whichever activity comes back to the
 * front recreates itself to take the engine over (see [EngineOwnership]).
 * Dart keeps the bubble to its one conversation (`AndroidBubble`).
 */
class BubbleActivity : FlutterFragmentActivity() {

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        MainActivity.provideRunningEngine(applicationContext)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // Configured once in MainActivity.provideEngine.
    }

    override fun createFlutterFragment(): FlutterFragment =
        super.createFlutterFragment().apply {
            arguments?.putBoolean("destroy_engine_with_fragment", false)
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        pendingRoomId = intent.getStringExtra("shortcutId")
        super.onCreate(savedInstanceState)
        EngineHandoff.ownership.attached(this)
    }

    // Lets the firm press bridge see each touch (see FirmPressBridge); the
    // touch is dispatched as it would be without it.
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        FirmPressBridge.observe(ev, resources.displayMetrics.density)
        return super.dispatchTouchEvent(ev)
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
    }

    override fun onResume() {
        super.onResume()
        val roomId = intent.getStringExtra("shortcutId") ?: return
        // The Dart side also asks for pendingRoomId once it is ready, which
        // covers a cold start where this call arrives before it listens.
        MainActivity.engine?.let {
            MethodChannel(it.dartExecutor.binaryMessenger, CHANNEL_NAME)
                .invokeMethod("openRoom", roomId)
        }
    }

    /** Starts the full app and closes this bubble. */
    fun openInApp() {
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
        )
        finish()
    }

    companion object {
        const val CHANNEL_NAME = "chat.fluffy.fluffychat/bubble"

        /** The room a bubble was opened for, until Dart takes it. */
        var pendingRoomId: String? = null
    }
}

/** Which activity the shared Flutter engine is attached to. */
object EngineHandoff {
    val ownership = EngineOwnership<Activity>()

    val holder: Activity? get() = ownership.owner
}
