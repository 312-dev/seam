package chat.fluffy.fluffychat

import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import io.flutter.plugin.common.MethodChannel

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Bundle
import android.view.MotionEvent
import android.widget.Toast
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts

class MainActivity : FlutterFragmentActivity() {

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
    }


    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        return provideEngine(getApplicationContext())
    }

    /**
     * The system Photo Picker, registered before the activity starts so a
     * pick made before the activity is recreated is still delivered.
     */
    private val photoPicker = registerForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(),
    ) { uris -> MediaPickerBridge.instance?.onPicked(uris) }

    fun launchPhotoPicker() {
        photoPicker.launch(
            PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo),
        )
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Avatar AA lab (exp/avatar-aa): a debuggable build reads the lab's
        // launch extras before anything here makes the shared engine (the
        // splash handoff below does, before the fragment asks for it), as
        // engine arguments are read only then. Start with `am start -S`.
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0 && engine == null) {
            intent?.let {
                aaLabArgs = mapOf(
                    "mode" to it.getStringExtra("aa_mode"),
                    "variant" to it.getStringExtra("aa_variant"),
                    "sdf" to it.getBooleanExtra("aa_sdf", false),
                )
            }
        }
        rememberShareTarget(intent)
        SendingService.rememberTap(intent)
        super.onCreate(savedInstanceState)
        EngineHandoff.ownership.attached(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // The start screen takes over from the system splash screen (see
            // SplashHandoff); then put back the system bars Dart set.
            splashScreen.setOnExitAnimationListener(
                SplashHandoff(provideEngine(applicationContext).dartExecutor.binaryMessenger) {
                    (supportFragmentManager.findFragmentByTag(FLUTTER_FRAGMENT_TAG) as? FlutterFragment)
                        ?.updateSystemUiOverlays()
                },
            )
        }
    }

    override fun onNewIntent(intent: Intent) {
        // Before super, which hands the share to receive_sharing_intent.
        rememberShareTarget(intent)
        SendingService.rememberTap(intent)
        // While a chat bubble holds the engine, super cannot hand the intent
        // on: the recreate that takes the engine back gets it instead (see
        // RetakeIntents).
        if (RetakeIntents.keepsForRecreate(holdsEngine = EngineHandoff.holder === this)) {
            setIntent(intent)
        }
        super.onNewIntent(intent)
    }

    /**
     * A Direct Share names the chosen conversation's shortcut: a room ID, or
     * `contact_<id>` for a merged contact.
     */
    private fun rememberShareTarget(intent: Intent?) {
        if (intent == null) return
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE) return
        pendingShareShortcutId = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)
    }

    // Lets the firm press bridge see each touch; the touch is dispatched as
    // it would be without it.
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        FirmPressBridge.observe(ev, resources.displayMetrics.density)
        return super.dispatchTouchEvent(ev)
    }

    override fun onStart() {
        super.onStart()
        // A chat bubble took the shared engine; recreate to take it back
        // (see EngineOwnership).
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
        // The window is gone for good: a Dart call still waiting on the
        // picker would otherwise wait for ever.
        if (isFinishing) MediaPickerBridge.instance?.abandon()
        EngineHandoff.ownership.destroyed(this)
    }

    override fun onResume() {
        super.onResume()
        engine?.let {
            MethodChannel(it.dartExecutor.binaryMessenger, BubbleActivity.CHANNEL_NAME)
                .invokeMethod("leaveBubble", null)
        }
        // After leaving the bubble, so the chat opens in the full app.
        SendingService.openTapped()
        // The plugins have read a share or link by now; the next recreate
        // must not bring it again.
        if (EngineHandoff.holder === this && RetakeIntents.spentOnResume(intent?.action)) {
            setIntent(Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN))
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // Configured once in provideEngine.
    }

    // Prevent Flutter engine gets destroyed on back button close.
    override fun createFlutterFragment(): FlutterFragment =
        super.createFlutterFragment().apply {
            arguments?.putBoolean("destroy_engine_with_fragment", false)
        }

    companion object {
        var engine: FlutterEngine? = null

        /** The avatar AA lab's launch extras (exp/avatar-aa only). */
        var aaLabArgs: Map<String, Any?> = emptyMap()

        const val SHARE_CHANNEL_NAME = "chat.fluffy.fluffychat/share"

        /** FlutterFragmentActivity's tag for its fragment, which it keeps private. */
        private const val FLUTTER_FRAGMENT_TAG = "flutter_fragment"

        /** The shortcut a Direct Share picked, until Dart takes it. */
        var pendingShareShortcutId: String? = null
        fun provideEngine(context: Context): FlutterEngine {
            engine?.let { return it }
            val sdf = aaLabArgs["sdf"] == true
            val eng = FlutterEngine(
                context,
                if (sdf) arrayOf("--impeller-use-sdfs") else emptyArray(),
                true,
                false,
            )
            engine = eng
            MethodChannel(eng.dartExecutor.binaryMessenger, "seam/aa_lab")
                .setMethodCallHandler { call, result ->
                    if (call.method == "args") result.success(aaLabArgs) else result.notImplemented()
                }
            // These channels are registered with the engine rather than an
            // activity: a push that starts the app in the background
            // (UnifiedPushService) or a bubble opened while it is closed runs
            // Dart with no MainActivity, and the push helper needs the
            // conversation channel to show the message.
            MethodChannel(eng.dartExecutor.binaryMessenger, ConversationNotifications.CHANNEL_NAME)
                .setMethodCallHandler(ConversationNotifications(context.applicationContext))
            MethodChannel(eng.dartExecutor.binaryMessenger, EffectHaptics.CHANNEL_NAME)
                .setMethodCallHandler(EffectHaptics(context.applicationContext))
            MethodChannel(eng.dartExecutor.binaryMessenger, NetworkMetering.CHANNEL_NAME)
                .setMethodCallHandler(NetworkMetering(context.applicationContext))
            MethodChannel(eng.dartExecutor.binaryMessenger, DataDetectors.CHANNEL_NAME)
                .setMethodCallHandler(DataDetectors(context.applicationContext))
            MethodChannel(eng.dartExecutor.binaryMessenger, FirmPressBridge.CHANNEL_NAME)
                .setMethodCallHandler(FirmPressBridge())
            val mediaPicker = MediaPickerBridge(context.applicationContext)
            MethodChannel(eng.dartExecutor.binaryMessenger, MediaPickerBridge.CHANNEL_NAME)
                .also { mediaPicker.channel = it }
                .setMethodCallHandler(mediaPicker)
            MethodChannel(eng.dartExecutor.binaryMessenger, SpellCheckBridge.CHANNEL_NAME)
                .setMethodCallHandler(SpellCheckBridge(context.applicationContext))
            MethodChannel(eng.dartExecutor.binaryMessenger, SendingService.CHANNEL_NAME)
                .also { SendingService.channel = it }
                .setMethodCallHandler(SendingService.Bridge(context.applicationContext))
            ShareSheetActivity.register(eng)
            MethodChannel(eng.dartExecutor.binaryMessenger, BubbleActivity.CHANNEL_NAME)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "takePendingRoom" -> {
                            result.success(BubbleActivity.pendingRoomId)
                            BubbleActivity.pendingRoomId = null
                        }
                        // The bubble's "Open in app": the full app takes the
                        // conversation Dart already shows, and the bubble closes.
                        "openInApp" -> {
                            (EngineHandoff.holder as? BubbleActivity)?.openInApp()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            MethodChannel(eng.dartExecutor.binaryMessenger, SHARE_CHANNEL_NAME)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "takeShareTarget" -> {
                            result.success(pendingShareShortcutId)
                            pendingShareShortcutId = null
                        }
                        // A share from the share sheet was sent or left:
                        // Seam's task goes behind the app that shared.
                        "returnToSourceApp" -> {
                            call.argument<String>("toast")?.let {
                                Toast.makeText(context.applicationContext, it, Toast.LENGTH_SHORT).show()
                            }
                            (EngineHandoff.holder as? MainActivity)?.moveTaskToBack(true)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            return eng
        }

        // Make push services run in the same engine.
        // https://codeberg.org/UnifiedPush/flutter-connector/src/branch/main/unifiedpush_android/android/src/main/kotlin/org/unifiedpush/flutter/connector/UnifiedPushService.kt#L17-L32
        fun provideRunningEngine(context: Context): FlutterEngine {
            var eng = engine
            if (eng == null) {
                eng = provideEngine(context)
                eng.getLocalizationPlugin().sendLocalesToFlutter(
                    context.getResources().getConfiguration())
                eng.getDartExecutor().executeDartEntrypoint(
                    DartEntrypoint.createDefault())
            }
            return eng
        }
    }
}
