package com.parentcontrol.parent_control

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * Android Foreground Service of type MICROPHONE.
 *
 * Delegates session coordination, notification preflight, capture watchdog,
 * and monotonic device-session-state reconciliation to [AssistanceFgsCoordinator].
 */
class AudioAssistanceService : Service() {
    enum class WatchdogDecision { KEEP_RUNNING, STOP }
    enum class StartDisposition { START, ALREADY_RUNNING, BUSY_OTHER_SESSION }

    companion object {
        const val CHANNEL_ID = "audio_assistance_channel"
        const val NOTIFICATION_ID = 4303
        const val ACTION_STOP = "com.parentcontrol.parent_control.ACTION_STOP_AUDIO_ASSISTANCE"
        const val EXTRA_SESSION_ID = AssistanceFgsCoordinator.EXTRA_SESSION_ID

        const val REASON_PERMISSION_DENIED = AssistanceFgsCoordinator.REASON_PERMISSION_DENIED
        const val REASON_NOTIFICATION_PERMISSION_REQUIRED =
            AssistanceFgsCoordinator.REASON_NOTIFICATION_PERMISSION_REQUIRED
        const val REASON_START_FOREGROUND_FAILED = AssistanceFgsCoordinator.REASON_START_FOREGROUND_FAILED
        const val REASON_START_FOREGROUND_SERVICE_FAILED =
            AssistanceFgsCoordinator.REASON_START_FOREGROUND_SERVICE_FAILED
        const val REASON_SESSION_MISMATCH = AssistanceFgsCoordinator.REASON_SESSION_MISMATCH
        const val REASON_CAPTURE_LOST = AssistanceFgsCoordinator.REASON_CAPTURE_LOST
        const val REASON_TASK_REMOVED_ACTIVE = AssistanceFgsCoordinator.REASON_TASK_REMOVED_ACTIVE
        const val REASON_SESSION_ENDED_BY_PARENT = AssistanceFgsCoordinator.REASON_SESSION_ENDED_BY_PARENT

        const val CAPTURE_HEARTBEAT_TIMEOUT_MS = AssistanceFgsCoordinator.CAPTURE_HEARTBEAT_TIMEOUT_MS

        private val bindingSpec = AssistanceFgsCoordinator.ServiceBindingSpec(
            kind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
            serviceClass = AudioAssistanceService::class.java,
            channelId = CHANNEL_ID,
            channelNameRes = R.string.audio_assistance_channel_name,
            channelDescriptionRes = R.string.audio_assistance_channel_description,
            notificationId = NOTIFICATION_ID,
            fgsTypeMask = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
            wakeLockTag = "parentcontrol:audio_assistance"
        )

        val isRunning: Boolean
            get() = AssistanceFgsCoordinator.isRunning &&
                AssistanceFgsCoordinator.activeKind == AssistanceFgsCoordinator.ModalityKind.AUDIO

        val activeSessionId: String?
            get() = if (isRunning) AssistanceFgsCoordinator.activeSessionId else null

        val lastError: String?
            get() = AssistanceFgsCoordinator.lastError

        val isCaptureHealthy: Boolean
            get() = isRunning && AssistanceFgsCoordinator.isCaptureHealthy

        val captureHeartbeatAgeMs: Long?
            get() = if (isRunning) AssistanceFgsCoordinator.captureHeartbeatAgeMs else null

        fun startDisposition(
            running: Boolean,
            currentSessionId: String?,
            requestedSessionId: String?
        ): StartDisposition = when (
            AssistanceFgsCoordinator.startDisposition(
                running = running,
                currentSessionId = currentSessionId,
                currentKind = if (running) AssistanceFgsCoordinator.ModalityKind.AUDIO else null,
                requestedSessionId = requestedSessionId,
                requestedKind = AssistanceFgsCoordinator.ModalityKind.AUDIO
            )
        ) {
            AssistanceFgsCoordinator.StartDisposition.START -> StartDisposition.START
            AssistanceFgsCoordinator.StartDisposition.ALREADY_RUNNING -> StartDisposition.ALREADY_RUNNING
            AssistanceFgsCoordinator.StartDisposition.BUSY_OTHER_SESSION -> StartDisposition.BUSY_OTHER_SESSION
        }

        fun stopTargetsOtherSession(currentSessionId: String?, stopSessionId: String?): Boolean =
            AssistanceFgsCoordinator.stopTargetsOtherSession(
                currentSessionId = currentSessionId,
                currentKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                stopSessionId = stopSessionId,
                stopKind = AssistanceFgsCoordinator.ModalityKind.AUDIO
            )

        fun captureWatchdogAction(running: Boolean, lastHeartbeatAt: Long, now: Long): WatchdogDecision =
            when (
                AssistanceFgsCoordinator.captureWatchdogAction(
                    running = running,
                    startedAtElapsed = 0L,
                    lastHeartbeatAtElapsed = lastHeartbeatAt,
                    receivedFirstHeartbeat = lastHeartbeatAt > 0L,
                    nowElapsed = now
                )
            ) {
                AssistanceFgsCoordinator.WatchdogDecision.KEEP_RUNNING -> WatchdogDecision.KEEP_RUNNING
                AssistanceFgsCoordinator.WatchdogDecision.STOP -> WatchdogDecision.STOP
            }

        fun noteCaptureHeartbeat(
            sessionId: String?,
            generation: Long? = null,
            sequence: Long? = null,
            audioTrackLive: Boolean? = null,
            invalidate: Boolean = false
        ): Boolean =
            AssistanceFgsCoordinator.noteCaptureHeartbeat(
                sessionId = sessionId,
                kind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                generation = generation,
                sequence = sequence,
                audioTrackLive = audioTrackLive,
                invalidate = invalidate
            )

        fun startBlockReason(
            @Suppress("UNUSED_PARAMETER") sdkInt: Int,
            microphoneGranted: Boolean,
            notificationsGranted: Boolean
        ): String? = AssistanceFgsCoordinator.startBlockReason(
            kind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
            microphoneGranted = microphoneGranted,
            cameraGranted = true,
            notificationsEnabled = notificationsGranted
        )

        fun sessionWatchdogAction(status: String?): WatchdogDecision = when {
            status.isNullOrBlank() -> WatchdogDecision.KEEP_RUNNING
            AssistanceFgsCoordinator.sessionStatusIsOpen(status) -> WatchdogDecision.KEEP_RUNNING
            else -> WatchdogDecision.STOP
        }

        fun shouldStopForSessionStatus(status: String): Boolean =
            sessionWatchdogAction(status) == WatchdogDecision.STOP

        fun ensureNotificationChannel(context: Context) {
            AssistanceFgsCoordinator.ensureChannel(context, bindingSpec)
        }

        fun start(context: Context, sessionId: String? = null): Boolean =
            AssistanceFgsCoordinator.requestStart(context, bindingSpec, sessionId)

        fun stop(context: Context) {
            AssistanceFgsCoordinator.requestStop(context, AudioAssistanceService::class.java)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            return AssistanceFgsCoordinator.handleNotificationStop(
                service = this,
                spec = bindingSpec,
                requestedSessionId = intent.getStringExtra(EXTRA_SESSION_ID),
                stopStartId = startId
            )
        }
        return AssistanceFgsCoordinator.handleServiceStartCommand(
            service = this,
            spec = bindingSpec,
            intent = intent,
            startId = startId,
            notificationBuilder = { svc, sid -> buildNotification(svc, sid) }
        )
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        AssistanceFgsCoordinator.handleTaskRemoved(AssistanceFgsCoordinator.ModalityKind.AUDIO)
        super.onTaskRemoved(rootIntent)
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        AssistanceFgsCoordinator.handleSystemTimeout(this, bindingSpec)
    }

    override fun onDestroy() {
        AssistanceFgsCoordinator.handleServiceDestroyed(this, AssistanceFgsCoordinator.ModalityKind.AUDIO)
        super.onDestroy()
    }

    private fun buildNotification(service: Service, sessionId: String?): Notification {
        val openIntent = Intent(service, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPendingIntent = PendingIntent.getActivity(
            service,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = Intent(service, AudioAssistanceService::class.java).apply {
            action = ACTION_STOP
            (AssistanceFgsCoordinator.activeSessionId ?: sessionId)?.let { putExtra(EXTRA_SESSION_ID, it) }
        }
        val stopPendingIntent = PendingIntent.getService(
            service,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(service, CHANNEL_ID)
            .setContentTitle(service.getString(R.string.audio_assistance_notification_title))
            .setContentText(service.getString(R.string.audio_assistance_notification_text))
            .setSmallIcon(R.drawable.ic_stat_guardian)
            .setContentIntent(openPendingIntent)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                service.getString(R.string.audio_assistance_stop_action),
                stopPendingIntent
            )
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .build()
    }
}
