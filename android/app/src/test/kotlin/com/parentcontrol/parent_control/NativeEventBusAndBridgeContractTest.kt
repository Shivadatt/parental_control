package com.parentcontrol.parent_control

import android.app.NotificationManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM tests for canonical [NativeEventBus] payloads and [NativePermissions]
 * OD-D07-02 notification preflight rules.
 */
class NativeEventBusAndBridgeContractTest {
    @Test
    fun canonicalEventPayloadContainsAllAcceptedD07Fields() {
        val stopPayload = NativeEventBus.buildAssistanceEventPayload(
            type = "assistance_stopped",
            sessionId = "s-42",
            kind = "video",
            reason = AssistanceFgsCoordinator.REASON_CHILD_STOPPED,
            generation = 7L,
            requiresServerTermination = true
        )
        assertEquals("assistance_stopped", stopPayload["type"])
        assertEquals("s-42", stopPayload["sessionId"])
        assertEquals("video", stopPayload["kind"])
        assertEquals("child_stopped", stopPayload["reason"])
        assertEquals(7L, stopPayload["generation"])
        assertEquals(true, stopPayload["requiresServerTermination"])
    }

    @Test
    fun notificationAccessEvaluationEnforcesApi30Through37AndChannelState() {
        // API 30-32: app notifications disabled must still block.
        assertFalse(
            NativePermissions.evaluateNotificationAccess(
                sdkInt = 30,
                notificationsEnabled = false,
                postNotificationsGranted = true,
                channelImportance = NotificationManager.IMPORTANCE_LOW
            )
        )
        // API 33+: missing POST_NOTIFICATIONS blocks.
        assertFalse(
            NativePermissions.evaluateNotificationAccess(
                sdkInt = 33,
                notificationsEnabled = true,
                postNotificationsGranted = false,
                channelImportance = NotificationManager.IMPORTANCE_LOW
            )
        )
        // Blocked channel importance blocks even if app toggle enabled.
        assertFalse(
            NativePermissions.evaluateNotificationAccess(
                sdkInt = 36,
                notificationsEnabled = true,
                postNotificationsGranted = true,
                channelImportance = NotificationManager.IMPORTANCE_NONE
            )
        )
        // Allowed when uncreated channel (null) or active importance with perms.
        assertTrue(
            NativePermissions.evaluateNotificationAccess(
                sdkInt = 36,
                notificationsEnabled = true,
                postNotificationsGranted = true,
                channelImportance = null
            )
        )
    }
}
