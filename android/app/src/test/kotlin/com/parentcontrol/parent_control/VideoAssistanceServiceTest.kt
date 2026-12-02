package com.parentcontrol.parent_control

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * JVM unit tests for [VideoAssistanceService] permission preflight and channel
 * isolation invariants (DEF-003, DEF-004, OD-D07-01, OD-D07-02).
 */
class VideoAssistanceServiceTest {
    @Test
    fun channelAndNotificationIdentityAreDistinctFromAudio() {
        assertNotEquals(AudioAssistanceService.CHANNEL_ID, VideoAssistanceService.CHANNEL_ID)
        assertNotEquals(AudioAssistanceService.NOTIFICATION_ID, VideoAssistanceService.NOTIFICATION_ID)
        assertNotEquals(AudioAssistanceService.ACTION_STOP, VideoAssistanceService.ACTION_STOP)
    }

    @Test
    fun videoRequiresBothMicrophoneAndCameraPermissionsWithNoSilentDowngrade() {
        assertEquals(
            AssistanceFgsCoordinator.REASON_PERMISSION_DENIED,
            VideoAssistanceService.startBlockReason(
                microphoneGranted = false,
                cameraGranted = true,
                notificationsEnabled = true
            )
        )
        assertEquals(
            AssistanceFgsCoordinator.REASON_PERMISSION_DENIED,
            VideoAssistanceService.startBlockReason(
                microphoneGranted = true,
                cameraGranted = false,
                notificationsEnabled = true
            )
        )
    }

    @Test
    fun videoRequiresEnabledNotificationsAcrossAllApiLevels() {
        assertEquals(
            AssistanceFgsCoordinator.REASON_NOTIFICATION_PERMISSION_REQUIRED,
            VideoAssistanceService.startBlockReason(
                microphoneGranted = true,
                cameraGranted = true,
                notificationsEnabled = false
            )
        )
        assertNull(
            VideoAssistanceService.startBlockReason(
                microphoneGranted = true,
                cameraGranted = true,
                notificationsEnabled = true
            )
        )
    }
}
