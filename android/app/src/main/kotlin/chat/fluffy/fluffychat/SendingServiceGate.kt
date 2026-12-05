package chat.fluffy.fluffychat

/** What the notification of the sends in flight says, as Dart sends it. */
data class SendingNotice(
    /** "Sending 2 files", in the user's language. */
    val title: String,
    /** The notification channel's name in the system settings. */
    val channelName: String,
    /** The files of every send in flight. */
    val files: Int,
    /** Of those, the files that are through, sent or failed. */
    val done: Int,
    /** The app route of the chat a tap on the notification opens. */
    val route: String,
)

/**
 * Decides when [SendingService] starts, updates its notification and stops,
 * from Dart's `show` and `hide` calls and the service's own start.
 *
 * A service started with `startForegroundService()` must call
 * `startForeground()` before it stops: stopping it earlier makes the system
 * crash the app ("Context.startForegroundService() did not then call
 * Service.startForeground()"). So a `hide` that arrives while the start is
 * still on its way does not stop anything; the service comes up, goes into
 * the foreground and then stops at once ([started] returns false).
 *
 * Every call happens on the main thread: method channel calls and service
 * callbacks both run there.
 */
class SendingServiceGate {
    enum class Step {
        /** Start the service. */
        START,

        /** Post the new notice on the running service's notification. */
        UPDATE,

        /** Take the running service out of the foreground and stop it. */
        STOP,

        /** Nothing to do now. */
        NONE,
    }

    private enum class Phase { STOPPED, STARTING, RUNNING }

    private var phase = Phase.STOPPED

    /** The notice to show; null once Dart said the last send ended. */
    var wanted: SendingNotice? = null
        private set

    /**
     * The last notice Dart sent, kept after a `hide`: a service that has to
     * come up only to stop again still needs a notification for
     * `startForeground()`.
     */
    var last: SendingNotice? = null
        private set

    /** Dart shows [notice]: the first send began, or a file went through. */
    fun show(notice: SendingNotice): Step {
        wanted = notice
        last = notice
        return when (phase) {
            Phase.STOPPED -> {
                phase = Phase.STARTING
                Step.START
            }
            // The service posts the newest notice when it comes up.
            Phase.STARTING -> Step.NONE
            Phase.RUNNING -> Step.UPDATE
        }
    }

    /** Dart hides the notice: the last send ended, sent, failed or cancelled. */
    fun hide(): Step {
        wanted = null
        return when (phase) {
            Phase.RUNNING -> {
                phase = Phase.STOPPED
                Step.STOP
            }
            // A start on its way stops itself in [started].
            Phase.STARTING, Phase.STOPPED -> Step.NONE
        }
    }

    /**
     * The service is in `onStartCommand` and has just gone into the
     * foreground. Returns whether it stays there: false when the sends
     * ended while it was starting, and it stops again at once.
     */
    fun started(): Boolean {
        val stays = wanted != null
        phase = if (stays) Phase.RUNNING else Phase.STOPPED
        return stays
    }

    /**
     * The start failed: the system refused it (Seam was no longer in
     * front, or the dataSync time is used up) or `startForeground()` threw.
     * The next [show] tries again.
     */
    fun failed() {
        phase = Phase.STOPPED
    }

    /** The running service was stopped by the system, not by [hide]. */
    fun ended() {
        if (phase == Phase.RUNNING) phase = Phase.STOPPED
    }
}
