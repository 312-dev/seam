package chat.fluffy.fluffychat

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.animation.PathInterpolator
import android.window.SplashScreen
import android.window.SplashScreenView
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Hands the Android 12+ system splash screen over to the start screen
 * (lib/widgets/seam_startup.dart) without a jump.
 *
 * The splash screen's icon (drawable/seam_splash_icon.xml) plays the opening
 * of the stitch loader's loop. Once the app has drawn its first frame the
 * system passes the splash screen to the activity, still on top and still
 * animating, and calls this listener. It tells Dart when the icon began; the
 * loader draws the same moment of the loop underneath, answers "drawn", and
 * the splash screen is removed at once, so the stitch being sewn carries on
 * in Flutter. When the loader cannot take over ("fade": the app is already
 * showing, the splash screen had no icon, or reduced motion holds the loader
 * still) or Dart does not answer within [ANSWER_MS], the splash screen fades
 * out over the app instead, as the start screen itself fades.
 *
 * [onRemoved] runs once the splash screen is gone: on Android 12 removing it
 * restores the system bar colours it found, so the activity puts back the
 * ones Dart set.
 */
@RequiresApi(Build.VERSION_CODES.S)
class SplashHandoff(
    private val messenger: BinaryMessenger,
    private val onRemoved: () -> Unit,
) : SplashScreen.OnExitAnimationListener {

    override fun onSplashScreenExit(view: SplashScreenView) {
        val channel = MethodChannel(messenger, CHANNEL_NAME)
        val main = Handler(Looper.getMainLooper())
        var settled = false
        fun settle(drawn: Boolean) {
            if (settled) return
            settled = true
            if (drawn) {
                view.remove()
                onRemoved()
                channel.invokeMethod("released", null)
            } else {
                view.animate()
                    .alpha(0f)
                    .setDuration(FADE_MS)
                    // Flutter's Curves.ease, as the start screen's own fade.
                    .setInterpolator(PathInterpolator(.25f, .1f, .25f, 1f))
                    .withEndAction {
                        view.remove()
                        onRemoved()
                    }
            }
        }
        main.postDelayed({ settle(false) }, ANSWER_MS)
        channel.invokeMethod(
            "takeOver",
            view.iconAnimationStart?.toEpochMilli(),
            object : MethodChannel.Result {
                override fun success(result: Any?) = settle(result == "drawn")

                override fun error(code: String, message: String?, details: Any?) = settle(false)

                override fun notImplemented() = settle(false)
            },
        )
    }

    companion object {
        const val CHANNEL_NAME = "chat.fluffy.fluffychat/splash"

        /** How long Dart may take to draw the icon's pose. */
        const val ANSWER_MS = 1000L

        const val FADE_MS = 500L
    }
}
