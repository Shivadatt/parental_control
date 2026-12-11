package com.parentcontrol.parent_control

import com.parentcontrol.parent_control.GuardianService.Companion.INITIAL_RETRY_MS
import com.parentcontrol.parent_control.GuardianService.Companion.MAX_RETRY_MS
import com.parentcontrol.parent_control.GuardianService.Companion.UsageRetryState
import com.parentcontrol.parent_control.GuardianService.Companion.UsageUploadErrorCategory
import com.parentcontrol.parent_control.GuardianService.Companion.UsageUploadResult
import com.parentcontrol.parent_control.GuardianService.Companion.executeCommandUsageUpload
import com.parentcontrol.parent_control.GuardianService.Companion.executeScheduledUsageUpload
import com.parentcontrol.parent_control.GuardianService.Companion.isUsageUploadEligible
import com.parentcontrol.parent_control.GuardianService.Companion.resetUsageRetryStateOnConfigChange
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UsageUploadAuthSuppressionTest {

    companion object {
        private const val DEBUG_INTERVAL_MS = 120_000L
        private const val RELEASE_INTERVAL_MS = 3_600_000L
        private const val TICK_MS = 10_000L
        private const val T0 = 1_700_000_000_000L
    }

    @Test
    fun http401_activatesAuthenticationSuppression() {
        var calls = 0
        val paused = executeScheduledUsageUpload(
            state = UsageRetryState(lastSuccessAtMs = T0 - RELEASE_INTERVAL_MS),
            nowMs = T0,
            intervalMs = RELEASE_INTERVAL_MS
        ) {
            calls += 1
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, statusCode = 401)
        }
        assertEquals(1, calls)
        assertTrue(paused.authPaused)
        assertEquals(T0, paused.lastAttemptAtMs)
        assertEquals(T0 - RELEASE_INTERVAL_MS, paused.lastSuccessAtMs)
        assertFalse(isUsageUploadEligible(paused, T0 + TICK_MS, RELEASE_INTERVAL_MS))
    }

    @Test
    fun http403_activatesAuthenticationSuppression() {
        var calls = 0
        val paused = executeScheduledUsageUpload(
            state = UsageRetryState(),
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS
        ) {
            calls += 1
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, statusCode = 403)
        }
        assertEquals(1, calls)
        assertTrue(paused.authPaused)
        assertFalse(isUsageUploadEligible(paused, T0 + TICK_MS, DEBUG_INTERVAL_MS))
    }

    @Test
    fun repeatedSchedulerTicksAndAdvancingBeyond15MinAnd60Min_doNotClearSuppression() {
        var calls = 0
        var state = executeScheduledUsageUpload(
            state = UsageRetryState(),
            nowMs = T0,
            intervalMs = RELEASE_INTERVAL_MS
        ) {
            calls += 1
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, statusCode = 401)
        }
        assertEquals(1, calls)

        // Repeated 10s ticks, >15m retry window, >60m release interval, >24h later
        val probeTimes = listOf(
            T0 + TICK_MS,
            T0 + INITIAL_RETRY_MS,
            T0 + MAX_RETRY_MS + 1_000L,
            T0 + RELEASE_INTERVAL_MS + 60_000L,
            T0 + 86_400_000L
        )
        for (now in probeTimes) {
            assertFalse(isUsageUploadEligible(state, now, DEBUG_INTERVAL_MS))
            assertFalse(isUsageUploadEligible(state, now, RELEASE_INTERVAL_MS))
            state = executeScheduledUsageUpload(state, now, RELEASE_INTERVAL_MS) {
                calls += 1
                UsageUploadResult.Success(1)
            }
        }
        assertEquals(1, calls)
        assertTrue(state.authPaused)
    }

    @Test
    fun requestUsageAndSyncPolicyCommands_doNotBypassAuthSuppression() {
        val paused = executeScheduledUsageUpload(
            state = UsageRetryState(),
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS
        ) {
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, statusCode = 403)
        }

        var cmdCalls = 0
        // Simulate repeated request_usage and sync_policy invocations while paused
        for (i in 1..4) {
            val outcome = executeCommandUsageUpload(
                state = paused,
                nowMs = T0 + i * TICK_MS
            ) {
                cmdCalls += 1
                UsageUploadResult.Success(5)
            }
            assertTrue(outcome.suppressedByAuthPause)
            assertNull(outcome.result)
            assertTrue(outcome.nextState.authPaused)
        }
        assertEquals(0, cmdCalls)
    }

    @Test
    fun configChangedReset_clearsAuthSuppressionAndAllowsSubsequentUpload() {
        val paused = executeScheduledUsageUpload(
            state = UsageRetryState(lastSuccessAtMs = T0 - DEBUG_INTERVAL_MS),
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS
        ) {
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, statusCode = 401)
        }
        assertTrue(paused.authPaused)

        val reset = resetUsageRetryStateOnConfigChange()
        assertFalse(reset.authPaused)
        assertEquals(0L, reset.lastSuccessAtMs)
        assertEquals(0, reset.consecutiveFailures)
        assertEquals(0L, reset.nextRetryEligibleAtMs)
        assertTrue(isUsageUploadEligible(reset, T0 + 1_000L, RELEASE_INTERVAL_MS))

        var calls = 0
        val recovered = executeScheduledUsageUpload(
            state = reset,
            nowMs = T0 + 1_000L,
            intervalMs = RELEASE_INTERVAL_MS
        ) {
            calls += 1
            UsageUploadResult.Success(uploadedCount = 4)
        }
        assertEquals(1, calls)
        assertFalse(recovered.authPaused)
        assertEquals(T0 + 1_000L, recovered.lastSuccessAtMs)
    }

    @Test
    fun configChangedWithStillInvalidCredentials_reactivatesSuppression() {
        val reset = resetUsageRetryStateOnConfigChange()
        var calls = 0
        val rePaused = executeScheduledUsageUpload(
            state = reset,
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS
        ) {
            calls += 1
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, statusCode = 403)
        }
        assertEquals(1, calls)
        assertTrue(rePaused.authPaused)
        assertFalse(isUsageUploadEligible(rePaused, T0 + DEBUG_INTERVAL_MS, DEBUG_INTERVAL_MS))
    }

    @Test
    fun transientFailuresAndZeroRowSuccess_preserveExistingBackoffAndNeverAuthPause() {
        val afterTransient = executeScheduledUsageUpload(
            state = UsageRetryState(),
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS,
            jitterFactor = 1.0
        ) {
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR, statusCode = 503)
        }
        assertFalse(afterTransient.authPaused)
        assertEquals(1, afterTransient.consecutiveFailures)
        assertEquals(T0 + INITIAL_RETRY_MS, afterTransient.nextRetryEligibleAtMs)

        val afterZeroRowSuccess = executeScheduledUsageUpload(
            state = afterTransient,
            nowMs = T0 + INITIAL_RETRY_MS,
            intervalMs = DEBUG_INTERVAL_MS
        ) {
            UsageUploadResult.Success(uploadedCount = 0)
        }
        assertFalse(afterZeroRowSuccess.authPaused)
        assertEquals(0, afterZeroRowSuccess.consecutiveFailures)
        assertEquals(T0 + INITIAL_RETRY_MS, afterZeroRowSuccess.lastSuccessAtMs)
    }
}
