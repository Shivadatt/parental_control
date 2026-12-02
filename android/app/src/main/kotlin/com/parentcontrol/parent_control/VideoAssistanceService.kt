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
 * Android Foreground Service of types CAMERA | MICROPHONE.
 *
 * Runs exclusively for child-consented Video assistance sessions (which capture
 * both camera and microphone) and displays an accurate Video+Mic notification.
 */
class VideoAssistanceService : Service() {
    companion object {
        const val CHANNEL_ID = "video_assistance_channel"
        const val NOTIFICATION_ID = 4304
        const val ACTION_STOP = "com.parentcontrol.parent_control.ACTION_STOP_VIDEO_ASSISTANCE"
        const val EXTRA_SESSION_ID = AssistanceFgsCoordinator.EXTRA_SESSION_ID

        private val bindingSpec = AssistanceFgsCoordinator.ServiceBindingSpec(
            kind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
            serviceClass = VideoAssistanceService::class.java,
            channelId = CHANNEL_ID,
            channelNameRes = R.string.video_assistance_channel_name,
            channelDescriptionRes = R.string.video_assistance_channel_description,
            notificationId = NOTIFICATION_ID,
            fgsTypeMask = ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA or
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
            wakeLockTag = "parentcontrol:video_assistance"
        )

        val isRunning: Boolean
            get() = AssistanceFgsCoordinator.isRunning &&
                AssistanceFgsCoordinator.activeKind == AssistanceFgsCoordinator.ModalityKind.VIDEO

        val activeSessionId: String?
            get() = if (isRunning) AssistanceFgsCoordinator.activeSessionId else null

        fun startBlockReason(
            microphoneGranted: Boolean,
            cameraGranted: Boolean,
            notificationsEnabled: Boolean
        ): String? = AssistanceFgsCoordinator.startBlockReason(
            kind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
            microphoneGranted = microphoneGranted,
            cameraGranted = cameraGranted,
            notificationsEnabled = notificationsEnabled
        )

        fun ensureNotificationChannel(context: Context) {
            AssistanceFgsCoordinator.ensureChannel(context, bindingSpec)
        }

        fun start(context: Context, sessionId: String? = null): Boolean =
            AssistanceFgsCoordinator.requestStart(context, bindingSpec, sessionId)

        fun stop(context: Context) {
            AssistanceFgsCoordinator.requestStop(context, VideoAssistanceService::class.java)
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
        AssistanceFgsCoordinator.handleTaskRemoved(AssistanceFgsCoordinator.ModalityKind.VIDEO)
        super.onTaskRemoved(rootIntent)
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        AssistanceFgsCoordinator.handleSystemTimeout(this, bindingSpec)
    }

    override fun onDestroy() {
        AssistanceFgsCoordinator.handleServiceDestroyed(this, AssistanceFgsCoordinator.ModalityKind.VIDEO)
        super.onDestroy()
    }

    private fun buildNotification(service: Service, sessionId: String?): Notification {
        val openIntent = Intent(service, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPendingIntent = PendingIntent.getActivity(
            service,
            2,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = Intent(service, VideoAssistanceService::class.java).apply {
            action = ACTION_STOP
            (AssistanceFgsCoordinator.activeSessionId ?: sessionId)?.let { putExtra(EXTRA_SESSION_ID, it) }
        }
        val stopPendingIntent = PendingIntent.getService(
            service,
            3,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(service, CHANNEL_ID)
            .setContentTitle(service.getString(R.string.video_assistance_notification_title))
            .setContentText(service.getString(R.string.video_assistance_notification_text))
            .setSmallIcon(R.drawable.ic_stat_guardian)
            .setContentIntent(openPendingIntent)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                service.getString(R.string.video_assistance_stop_action),
                stopPendingIntent
            )
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .build()
    }
}
