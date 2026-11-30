// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import android.os.Build
import android.view.MotionEvent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Reports Android's deep press to lib/utils/firm_press.dart, where it starts
 * the chat list's firm press (a peek at a chat, once the press is kept up).
 *
 * A phone without a force sensor still classifies a touch that is pressed in
 * firmly as `MotionEvent.CLASSIFICATION_DEEP_PRESS` (API 29 and later).
 * Flutter's pointer events do not carry the classification, so the activities
 * hand every touch they dispatch to [observe], which only looks: it never
 * consumes one, and the activity goes on to dispatch it as before.
 *
 * - `isDeepPressSupported` answers whether the platform classifies at all
 *   (API 29 or later). It cannot tell whether this phone's touch screen
 *   ever reports a deep press.
 * - `deepPress`, sent to Dart once per touch, when the touch first becomes a
 *   deep press: `x` and `y`, the position of the first pointer in logical
 *   pixels (the activity's pixels divided by its density, as Flutter's), and
 *   `t`, the event's time in milliseconds on the clock of Flutter's
 *   `PointerEvent.timeStamp`. Dart matches it to the finger that is down.
 *
 * MainActivity and BubbleActivity both call [observe], as both show the one
 * shared engine.
 */
class FirmPressBridge : MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isDeepPressSupported" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
            else -> result.notImplemented()
        }
    }

    companion object {
        const val CHANNEL_NAME = "chat.fluffy.fluffychat/firm_press"

        /** Whether the touch that is down has already been reported. */
        private var reported = false

        /**
         * Looks at [event], a touch the activity is about to dispatch, and
         * reports the first one of a touch that is classified as a deep press.
         * [density] is the activity's `displayMetrics.density`.
         */
        fun observe(event: MotionEvent, density: Float) {
            try {
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN,
                    MotionEvent.ACTION_UP,
                    MotionEvent.ACTION_CANCEL -> reported = false
                }
                if (reported || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
                if (event.classification != MotionEvent.CLASSIFICATION_DEEP_PRESS) return
                val engine = MainActivity.engine ?: return
                reported = true
                MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME).invokeMethod(
                    "deepPress",
                    mapOf(
                        "x" to (event.getX(0) / density).toDouble(),
                        "y" to (event.getY(0) / density).toDouble(),
                        "t" to event.eventTime,
                    ),
                )
            } catch (e: Exception) {
                // Reporting a deep press is never worth failing a touch.
            }
        }
    }
}
