package chat.fluffy.fluffychat

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps Seam's process running while attachments send, so compressing and
 * uploading go on with Seam in the background, the screen off or another
 * app in front.
 *
 * The sending itself happens in Dart (lib/utils/send_attachments.dart); this
 * service only holds the process in the foreground-service state. Without
 * it a backgrounded process is cached, and on Android 14 and later the
 * cached apps freezer stops it within seconds and drops its sockets. Dart
 * calls `show` when the first send begins and on each file that goes
 * through, and `hide` when the last send ends (lib/utils/send_keep_alive.dart).
 *
 * The type is dataSync, which Android 15 and later allow 6 hours in 24 in
 * the background, counted afresh each time the user brings Seam to the
 * front; sends always start there. The notification is silent and low
 * priority, says how many files are sending with a progress bar, and opens
 * the chat when tapped. The system holds it back for its first 10 seconds,
 * so a quick send shows none. With notifications denied the service still
 * runs, listed in the Task Manager instead of the shade.
 *
 * Swiping Seam away from Recents does not stop it: the system does not
 * kill a process with a foreground service when its task goes, so the
 * send finishes and the service stops after it. If the process dies
 * anyway (low memory, the Task Manager's Stop, force stop), the service
 * is not restarted (START_NOT_STICKY): there is no send left to finish.
 */
class SendingService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notice = gate.wanted ?: gate.last ?: SendingNotice(
            title = applicationInfo.loadLabel(packageManager).toString(),
            channelName = applicationInfo.loadLabel(packageManager).toString(),
            files = 0,
            done = 0,
            route = "",
        )
        // Before anything can stop it: a service started for the
        // foreground must get there first (see SendingServiceGate).
        try {
            val notification = notification(this, notice)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Unable to keep the sends running in the background", e)
            gate.failed()
            stopSelf()
            return START_NOT_STICKY
        }
        if (gate.started()) {
            current = this
        } else {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    /**
     * Android 15 and later: the dataSync time is used up. The system wants
     * the service stopped within seconds, or it crashes the app. The sends
     * still in flight carry on only until the process is frozen.
     */
    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.w(TAG, "The background sending time is used up; letting the process go")
        if (current === this) {
            current = null
            gate.ended()
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (current === this) {
            current = null
            gate.ended()
        }
        super.onDestroy()
    }

    /** Puts [notice] on the notification while the service runs. */
    private fun post(notice: SendingNotice) {
        getSystemService(NotificationManager::class.java)
            ?.notify(NOTIFICATION_ID, notification(this, notice))
    }

    /** The method call handler of [CHANNEL_NAME]. */
    class Bridge(private val context: Context) : MethodChannel.MethodCallHandler {
        override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
            when (call.method) {
                "show" -> {
                    val notice = SendingNotice(
                        title = call.argument<String>("title") ?: "",
                        channelName = call.argument<String>("channelName") ?: "",
                        files = call.argument<Int>("files") ?: 0,
                        done = call.argument<Int>("done") ?: 0,
                        route = call.argument<String>("route") ?: "",
                    )
                    result.success(show(context, notice))
                }
                "hide" -> {
                    hide()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    companion object {
        private const val TAG = "SendingService"

        const val CHANNEL_NAME = "chat.fluffy.fluffychat/sending"

        /** The notification channel; low importance: no sound, vibration or heads-up. */
        private const val NOTIFICATION_CHANNEL_ID = "sending"

        private const val NOTIFICATION_ID = 0x5E4D

        /** The extra of MainActivity's intent that names the chat to open. */
        private const val EXTRA_ROUTE = "chat.fluffy.fluffychat.SENDING_ROUTE"

        /**
         * Starts the main window on the chat at [route], which it opens once
         * in front (see [rememberTap] and [openTapped]).
         */
        fun openChatIntent(context: Context, route: String): Intent =
            Intent(context, MainActivity::class.java)
                .putExtra(EXTRA_ROUTE, route)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        private val gate = SendingServiceGate()

        /** The service while it runs in the foreground. */
        private var current: SendingService? = null

        /** Set by MainActivity.provideEngine; used to open a tapped chat. */
        var channel: MethodChannel? = null

        /** The chat a tap on the notification opens, until MainActivity resumes. */
        private var tappedRoute: String? = null

        /**
         * Starts the service, or updates its notification, with [notice].
         * Returns false when the system refused the start, which it does
         * once Seam is no longer in front (Android 12 and later).
         */
        fun show(context: Context, notice: SendingNotice): Boolean =
            when (gate.show(notice)) {
                SendingServiceGate.Step.START -> try {
                    val intent = Intent(context, SendingService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        context.startForegroundService(intent)
                    } else {
                        context.startService(intent)
                    }
                    true
                } catch (e: Exception) {
                    Log.w(TAG, "Unable to start sending in the background", e)
                    gate.failed()
                    false
                }
                SendingServiceGate.Step.UPDATE -> {
                    current?.post(notice)
                    true
                }
                else -> true
            }

        /** Stops the service and removes its notification: no send is left. */
        fun hide() {
            if (gate.hide() != SendingServiceGate.Step.STOP) return
            val service = current ?: return
            current = null
            service.stopForeground(STOP_FOREGROUND_REMOVE)
            service.stopSelf()
        }

        /** Remembers the chat [intent] opens when it is a tap on the notification. */
        fun rememberTap(intent: Intent?) {
            val route = intent?.getStringExtra(EXTRA_ROUTE) ?: return
            // A recreated activity gets the same intent and must not open
            // the chat a second time.
            intent.removeExtra(EXTRA_ROUTE)
            if (route.isNotEmpty()) tappedRoute = route
        }

        /** Opens the tapped chat in Dart; MainActivity calls it once in front. */
        fun openTapped() {
            val route = tappedRoute ?: return
            tappedRoute = null
            channel?.invokeMethod("openRoute", route)
        }

        private fun notification(context: Context, notice: SendingNotice): Notification {
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    NOTIFICATION_CHANNEL_ID,
                    notice.channelName,
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                }
                // Creating an existing channel only renames it.
                context.getSystemService(NotificationManager::class.java)
                    ?.createNotificationChannel(channel)
                Notification.Builder(context, NOTIFICATION_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
                    .setPriority(Notification.PRIORITY_LOW)
                    .setSound(null)
                    .setVibrate(null)
            }
            val tap = openChatIntent(context, notice.route)
            return builder
                .setSmallIcon(R.drawable.notifications_icon)
                .setContentTitle(notice.title)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setLocalOnly(true)
                // One file, or none through yet: no share of it to show.
                .setProgress(notice.files, notice.done, notice.done == 0)
                .setContentIntent(
                    PendingIntent.getActivity(
                        context,
                        NOTIFICATION_ID,
                        tap,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
                .build()
        }
    }
}
