package com.parentcontrol.parent_control

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GuardianServiceConnectivityAndHeartbeatTest {
    @Test
    fun heartbeatIntervalIsOneMinute() {
        assertEquals(60_000L, GuardianService.HEARTBEAT_MS)
    }

    @Test
    fun hasValidatedInternetRequiresBothCapabilities() {
        assertTrue(GuardianService.hasValidatedInternet(hasInternet = true, hasValidated = true))
        assertFalse(GuardianService.hasValidatedInternet(hasInternet = true, hasValidated = false))
        assertFalse(GuardianService.hasValidatedInternet(hasInternet = false, hasValidated = true))
        assertFalse(GuardianService.hasValidatedInternet(hasInternet = false, hasValidated = false))
    }
}
