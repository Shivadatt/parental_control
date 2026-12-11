package com.parentcontrol.parent_control

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class UsageUploadSchedulerConfigTest {

    companion object {
        private const val DEBUG_INTERVAL_MS = 120_000L
        private const val RELEASE_INTERVAL_MS = 3_600_000L
    }

    @Test
    fun tc01_debugBuildConfig_resolvesToTwoMinutes() {
        if (BuildConfig.DEBUG) {
            assertEquals(DEBUG_INTERVAL_MS, BuildConfig.USAGE_UPLOAD_INTERVAL_MS)
            assertEquals(DEBUG_INTERVAL_MS, GuardianService.USAGE_UPLOAD_MS)
        }
    }

    @Test
    fun tc02_releaseBuildConfig_resolvesToSixtyMinutes() {
        if (!BuildConfig.DEBUG) {
            assertEquals(RELEASE_INTERVAL_MS, BuildConfig.USAGE_UPLOAD_INTERVAL_MS)
            assertEquals(RELEASE_INTERVAL_MS, GuardianService.USAGE_UPLOAD_MS)
        }
    }

    @Test
    fun tc03_debugAndReleaseIsolation_buildTypesAreDistinct() {
        assertNotEquals(DEBUG_INTERVAL_MS, RELEASE_INTERVAL_MS)
        val expected = if (BuildConfig.DEBUG) DEBUG_INTERVAL_MS else RELEASE_INTERVAL_MS
        assertEquals(expected, BuildConfig.USAGE_UPLOAD_INTERVAL_MS)
        assertEquals(expected, GuardianService.USAGE_UPLOAD_MS)
        if (!BuildConfig.DEBUG) {
            assertNotEquals(DEBUG_INTERVAL_MS, BuildConfig.USAGE_UPLOAD_INTERVAL_MS)
        }
    }

    @Test
    fun tc04_schedulerGateBeforeInterval_returnsFalse() {
        val lastUploadAt = 1_700_000_000_000L
        assertFalse(
            GuardianService.isUsageUploadDue(
                nowMs = lastUploadAt + DEBUG_INTERVAL_MS - 1L,
                lastUploadAtMs = lastUploadAt,
                intervalMs = DEBUG_INTERVAL_MS
            )
        )
        assertFalse(
            GuardianService.isUsageUploadDue(
                nowMs = lastUploadAt + RELEASE_INTERVAL_MS - 1L,
                lastUploadAtMs = lastUploadAt,
                intervalMs = RELEASE_INTERVAL_MS
            )
        )
    }

    @Test
    fun tc05_schedulerGateAtInterval_returnsTrue() {
        val lastUploadAt = 1_700_000_000_000L
        assertTrue(
            GuardianService.isUsageUploadDue(
                nowMs = lastUploadAt + DEBUG_INTERVAL_MS,
                lastUploadAtMs = lastUploadAt,
                intervalMs = DEBUG_INTERVAL_MS
            )
        )
        assertTrue(
            GuardianService.isUsageUploadDue(
                nowMs = lastUploadAt + RELEASE_INTERVAL_MS,
                lastUploadAtMs = lastUploadAt,
                intervalMs = RELEASE_INTERVAL_MS
            )
        )
    }

    @Test
    fun tc06_schedulerGateAfterInterval_returnsTrue() {
        val lastUploadAt = 1_700_000_000_000L
        assertTrue(
            GuardianService.isUsageUploadDue(
                nowMs = lastUploadAt + DEBUG_INTERVAL_MS + 10_000L,
                lastUploadAtMs = lastUploadAt,
                intervalMs = DEBUG_INTERVAL_MS
            )
        )
        assertTrue(
            GuardianService.isUsageUploadDue(
                nowMs = lastUploadAt + RELEASE_INTERVAL_MS + 10_000L,
                lastUploadAtMs = lastUploadAt,
                intervalMs = RELEASE_INTERVAL_MS
            )
        )
    }

    @Test
    fun tc07_immediateFirstUpload_whenLastUploadIsZero() {
        val now = 1_700_000_000_000L
        assertTrue(
            GuardianService.isUsageUploadDue(
                nowMs = now,
                lastUploadAtMs = 0L
            )
        )
    }

    @Test
    fun tc08_failedUploadSemantics_preservesPreviousTimestamp() {
        val previous = 1_700_000_000_000L
        val now = previous + 120_000L

        assertEquals(
            previous,
            GuardianService.nextUsageUploadTimestamp(
                uploadedCount = 0,
                nowMs = now,
                previousLastUploadAtMs = previous
            )
        )
        assertEquals(
            now,
            GuardianService.nextUsageUploadTimestamp(
                uploadedCount = 12,
                nowMs = now,
                previousLastUploadAtMs = previous
            )
        )
    }
}
