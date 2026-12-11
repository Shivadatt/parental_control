package com.parentcontrol.parent_control

import com.parentcontrol.parent_control.GuardianService.Companion.INITIAL_RETRY_MS
import com.parentcontrol.parent_control.GuardianService.Companion.MAX_RETRY_MS
import com.parentcontrol.parent_control.GuardianService.Companion.UsageRetryState
import com.parentcontrol.parent_control.GuardianService.Companion.UsageUploadErrorCategory
import com.parentcontrol.parent_control.GuardianService.Companion.UsageUploadResult
import com.parentcontrol.parent_control.GuardianService.Companion.calculateRetryDelayMs
import com.parentcontrol.parent_control.GuardianService.Companion.isUsageUploadEligible
import com.parentcontrol.parent_control.GuardianService.Companion.nextUsageRetryState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UsageUploadRetryStateMachineTest {

    companion object {
        private const val DEBUG_INTERVAL_MS = 120_000L
        private const val RELEASE_INTERVAL_MS = 3_600_000L
        private const val TICK_MS = 10_000L
        private const val T0 = 1_700_000_000_000L
    }

    @Test
    fun initialImmediateUpload_isEligibleWhenLastSuccessIsZero() {
        val state = UsageRetryState()
        assertTrue(isUsageUploadEligible(state, T0, DEBUG_INTERVAL_MS))
        assertTrue(isUsageUploadEligible(state, T0, RELEASE_INTERVAL_MS))
    }

    @Test
    fun normalSuccessfulPeriodicUpload_updatesSuccessAndWaitsFullInterval() {
        val afterSuccess = nextUsageRetryState(
            UsageRetryState(),
            UsageUploadResult.Success(uploadedCount = 12),
            nowMs = T0
        )
        assertEquals(T0, afterSuccess.lastSuccessAtMs)
        assertEquals(T0, afterSuccess.lastAttemptAtMs)
        assertEquals(0, afterSuccess.consecutiveFailures)
        assertEquals(0L, afterSuccess.nextRetryEligibleAtMs)

        assertFalse(isUsageUploadEligible(afterSuccess, T0 + DEBUG_INTERVAL_MS - 1L, DEBUG_INTERVAL_MS))
        assertTrue(isUsageUploadEligible(afterSuccess, T0 + DEBUG_INTERVAL_MS, DEBUG_INTERVAL_MS))

        assertFalse(isUsageUploadEligible(afterSuccess, T0 + RELEASE_INTERVAL_MS - 1L, RELEASE_INTERVAL_MS))
        assertTrue(isUsageUploadEligible(afterSuccess, T0 + RELEASE_INTERVAL_MS, RELEASE_INTERVAL_MS))
    }

    @Test
    fun failedUpload_incrementsFailureCountAndPreservesLastSuccess() {
        val initial = UsageRetryState(lastSuccessAtMs = T0 - DEBUG_INTERVAL_MS)
        val afterFail = nextUsageRetryState(
            initial,
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR),
            nowMs = T0,
            jitterFactor = 1.0
        )
        assertEquals(T0 - DEBUG_INTERVAL_MS, afterFail.lastSuccessAtMs)
        assertEquals(T0, afterFail.lastAttemptAtMs)
        assertEquals(1, afterFail.consecutiveFailures)
        assertEquals(T0 + INITIAL_RETRY_MS, afterFail.nextRetryEligibleAtMs)
    }

    @Test
    fun firstRetryDelay_respectsInitialValueAndJitterBounds() {
        assertEquals(INITIAL_RETRY_MS, calculateRetryDelayMs(1, jitterFactor = 1.0))
        assertEquals(34_500L, calculateRetryDelayMs(1, jitterFactor = 1.15))
        // Jitter below 1.0 cannot reduce delay below INITIAL_RETRY_MS
        assertEquals(INITIAL_RETRY_MS, calculateRetryDelayMs(1, jitterFactor = 0.85))
    }

    @Test
    fun consecutiveFailures_increaseDelayExponentiallyAndCapAtMax() {
        assertEquals(30_000L, calculateRetryDelayMs(1, jitterFactor = 1.0))
        assertEquals(60_000L, calculateRetryDelayMs(2, jitterFactor = 1.0))
        assertEquals(120_000L, calculateRetryDelayMs(3, jitterFactor = 1.0))
        assertEquals(240_000L, calculateRetryDelayMs(4, jitterFactor = 1.0))
        assertEquals(480_000L, calculateRetryDelayMs(5, jitterFactor = 1.0))
        assertEquals(MAX_RETRY_MS, calculateRetryDelayMs(6, jitterFactor = 1.0))
        assertEquals(MAX_RETRY_MS, calculateRetryDelayMs(20, jitterFactor = 1.0))
    }

    @Test
    fun repeatedTenSecondTicksBeforeDeadline_doNotTriggerUpload() {
        val failed = nextUsageRetryState(
            UsageRetryState(lastSuccessAtMs = 0L),
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR),
            nowMs = T0,
            jitterFactor = 1.0
        )
        // T0 + 10s, T0 + 20s must NOT retry
        assertFalse(isUsageUploadEligible(failed, T0 + TICK_MS, DEBUG_INTERVAL_MS))
        assertFalse(isUsageUploadEligible(failed, T0 + 2 * TICK_MS, DEBUG_INTERVAL_MS))
        assertFalse(isUsageUploadEligible(failed, T0 + INITIAL_RETRY_MS - 1L, DEBUG_INTERVAL_MS))
        // Eligible at deadline
        assertTrue(isUsageUploadEligible(failed, T0 + INITIAL_RETRY_MS, DEBUG_INTERVAL_MS))
    }

    @Test
    fun jitter_cannotExceedMaxRetryDelayOrDropBelowInitialRetryDelay() {
        assertEquals(MAX_RETRY_MS, calculateRetryDelayMs(6, jitterFactor = 1.15))
        assertEquals(MAX_RETRY_MS, calculateRetryDelayMs(10, jitterFactor = 2.5))
        assertEquals(INITIAL_RETRY_MS, calculateRetryDelayMs(1, jitterFactor = 0.5))
    }

    @Test
    fun successfulRetry_resetsFailureCountAndStartsNormalInterval() {
        val failedTwice = nextUsageRetryState(
            nextUsageRetryState(
                UsageRetryState(),
                UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR),
                nowMs = T0,
                jitterFactor = 1.0
            ),
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR),
            nowMs = T0 + 30_000L,
            jitterFactor = 1.0
        )
        assertEquals(2, failedTwice.consecutiveFailures)

        val retryAt = T0 + 90_000L
        val recovered = nextUsageRetryState(
            failedTwice,
            UsageUploadResult.Success(uploadedCount = 5),
            nowMs = retryAt
        )
        assertEquals(0, recovered.consecutiveFailures)
        assertEquals(0L, recovered.nextRetryEligibleAtMs)
        assertEquals(retryAt, recovered.lastSuccessAtMs)
        assertFalse(isUsageUploadEligible(recovered, retryAt + TICK_MS, DEBUG_INTERVAL_MS))
        assertTrue(isUsageUploadEligible(recovered, retryAt + DEBUG_INTERVAL_MS, DEBUG_INTERVAL_MS))
    }

    @Test
    fun successfulZeroRowUpload_resetsRetryState() {
        val failing = nextUsageRetryState(
            UsageRetryState(),
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR),
            nowMs = T0,
            jitterFactor = 1.0
        )
        val emptySuccess = nextUsageRetryState(
            failing,
            UsageUploadResult.Success(uploadedCount = 0),
            nowMs = T0 + 30_000L
        )
        assertEquals(0, emptySuccess.consecutiveFailures)
        assertEquals(0L, emptySuccess.nextRetryEligibleAtMs)
        assertEquals(T0 + 30_000L, emptySuccess.lastSuccessAtMs)
        assertFalse(isUsageUploadEligible(emptySuccess, T0 + 40_000L, DEBUG_INTERVAL_MS))
    }

    @Test
    fun failedTransportOrAuthRequest_isClassifiedAsFailure() {
        val clientFail = nextUsageRetryState(
            UsageRetryState(lastSuccessAtMs = T0),
            UsageUploadResult.Failure(UsageUploadErrorCategory.CLIENT_ERROR, statusCode = 400),
            nowMs = T0 + RELEASE_INTERVAL_MS,
            jitterFactor = 1.0
        )
        assertEquals(1, clientFail.consecutiveFailures)
        assertFalse(clientFail.authPaused)
        assertEquals(T0, clientFail.lastSuccessAtMs)
        assertEquals(T0 + RELEASE_INTERVAL_MS + INITIAL_RETRY_MS, clientFail.nextRetryEligibleAtMs)

        val authFail = nextUsageRetryState(
            UsageRetryState(lastSuccessAtMs = T0),
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, statusCode = 401),
            nowMs = T0 + RELEASE_INTERVAL_MS,
            jitterFactor = 1.0
        )
        assertTrue(authFail.authPaused)
        assertEquals(T0, authFail.lastSuccessAtMs)
        assertEquals(Long.MAX_VALUE, authFail.nextRetryEligibleAtMs)
    }

    @Test
    fun requestUsageSuccess_resetsRetryStateAndPreventsImmediateDuplicateSchedulerUpload() {
        val failing = nextUsageRetryState(
            UsageRetryState(),
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR),
            nowMs = T0,
            jitterFactor = 1.0
        )
        val cmdAt = T0 + 15_000L
        val afterCmd = nextUsageRetryState(
            failing,
            UsageUploadResult.Success(uploadedCount = 3),
            nowMs = cmdAt
        )
        assertEquals(0, afterCmd.consecutiveFailures)
        assertEquals(cmdAt, afterCmd.lastSuccessAtMs)
        // Next 10s scheduler tick must NOT upload again
        assertFalse(isUsageUploadEligible(afterCmd, cmdAt + TICK_MS, DEBUG_INTERVAL_MS))
    }

    @Test
    fun requestUsageFailure_updatesRetryStateConsistently() {
        val cmdAt = T0 + 15_000L
        val afterCmdFail = nextUsageRetryState(
            UsageRetryState(lastSuccessAtMs = T0 - DEBUG_INTERVAL_MS),
            UsageUploadResult.Failure(UsageUploadErrorCategory.CLIENT_ERROR, statusCode = 400),
            nowMs = cmdAt,
            jitterFactor = 1.0
        )
        assertEquals(1, afterCmdFail.consecutiveFailures)
        assertEquals(cmdAt + INITIAL_RETRY_MS, afterCmdFail.nextRetryEligibleAtMs)
        assertFalse(isUsageUploadEligible(afterCmdFail, cmdAt + TICK_MS, DEBUG_INTERVAL_MS))
    }

    @Test
    fun processRestart_startsWithSafeDefaultRetryState() {
        val restarted = UsageRetryState()
        assertEquals(0L, restarted.lastSuccessAtMs)
        assertEquals(0, restarted.consecutiveFailures)
        assertTrue(isUsageUploadEligible(restarted, T0, RELEASE_INTERVAL_MS))
    }

    @Test
    fun timestampAndFailureCountArithmetic_handlesOverflowSafely() {
        val extremeState = UsageRetryState(
            lastSuccessAtMs = 1L,
            consecutiveFailures = Int.MAX_VALUE
        )
        val next = nextUsageRetryState(
            extremeState,
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR),
            nowMs = Long.MAX_VALUE - 1_000L,
            jitterFactor = 1.0
        )
        assertEquals(Int.MAX_VALUE, next.consecutiveFailures)
        assertEquals(Long.MAX_VALUE, next.nextRetryEligibleAtMs)
        assertEquals(MAX_RETRY_MS, calculateRetryDelayMs(Int.MAX_VALUE, jitterFactor = 1.15))
    }
}
