package com.parentcontrol.parent_control

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM unit tests for [AssistanceFgsCoordinator] pure decisions:
 * - Cross-modality mutual exclusion (Audio vs Video).
 * - Startup grace (20s) and steady-state capture watchdog (45s).
 * - Clock-safe monotonic lease calculation (AV-02.15 REV-D07-03).
 * - Fail-closed non-429 4xx and malformed response handling.
 */
class AssistanceFgsCoordinatorTest {
    private val audio = AssistanceFgsCoordinator.ModalityKind.AUDIO
    private val video = AssistanceFgsCoordinator.ModalityKind.VIDEO
    private val keep = AssistanceFgsCoordinator.WatchdogDecision.KEEP_RUNNING
    private val stop = AssistanceFgsCoordinator.WatchdogDecision.STOP

    private fun tracker(anchorElapsedMs: Long = 1_000_000L): AssistanceFgsCoordinator.LeaseTrackerState =
        AssistanceFgsCoordinator.LeaseTrackerState(
            sessionGeneration = 10L,
            expectedSessionId = "s-1",
            expectedKind = video,
            fallbackAnchorElapsedMs = anchorElapsedMs
        )

    private fun validActiveJson(
        leaseIso: String = "2026-12-02T12:01:30Z",
        kind: String = "video",
        sessionId: String = "s-1",
        status: String = "active",
        sessionOpen: Boolean = true
    ): JSONObject = JSONObject()
        .put("session_id", sessionId)
        .put("kind", kind)
        .put("status", status)
        .put("session_open", sessionOpen)
        .put("lease_expires_at", leaseIso)

    @Test
    fun mutualExclusionRejectsDifferentModalityOrDifferentSession() {
        assertEquals(
            AssistanceFgsCoordinator.StartDisposition.BUSY_OTHER_SESSION,
            AssistanceFgsCoordinator.startDisposition(true, "s-1", audio, "s-1", video)
        )
        assertEquals(
            AssistanceFgsCoordinator.StartDisposition.BUSY_OTHER_SESSION,
            AssistanceFgsCoordinator.startDisposition(true, "s-1", video, "s-2", video)
        )
        assertEquals(
            AssistanceFgsCoordinator.StartDisposition.ALREADY_RUNNING,
            AssistanceFgsCoordinator.startDisposition(true, "s-1", video, "s-1", video)
        )
    }

    @Test
    fun stopTargetsOtherSessionIncludesModalityCheck() {
        assertTrue(AssistanceFgsCoordinator.stopTargetsOtherSession("s-1", audio, "s-1", video))
        assertFalse(AssistanceFgsCoordinator.stopTargetsOtherSession("s-1", video, "s-1", video))
    }

    @Test
    fun startupGraceStopsAt20SecondsWithoutFirstHeartbeat() {
        val start = 100_000L
        assertEquals(
            keep,
            AssistanceFgsCoordinator.captureWatchdogAction(
                running = true,
                startedAtElapsed = start,
                lastHeartbeatAtElapsed = start,
                receivedFirstHeartbeat = false,
                nowElapsed = start + AssistanceFgsCoordinator.CAPTURE_STARTUP_GRACE_MS
            )
        )
        assertEquals(
            stop,
            AssistanceFgsCoordinator.captureWatchdogAction(
                running = true,
                startedAtElapsed = start,
                lastHeartbeatAtElapsed = start,
                receivedFirstHeartbeat = false,
                nowElapsed = start + AssistanceFgsCoordinator.CAPTURE_STARTUP_GRACE_MS + 1L
            )
        )
    }

    @Test
    fun non4294xxAndProtocolErrorsAreClassifiedDistinctly() {
        val auth401 = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = tracker(),
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = 1_015_000L,
            pollEndElapsedMs = 1_015_100L,
            httpStatus = 401,
            serverDateEpochMs = null,
            body = null
        )
        assertEquals(stop, auth401.decision)
        assertEquals(AssistanceFgsCoordinator.REASON_DEVICE_UNAUTHORIZED, auth401.stopReason)

        val auth403 = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = tracker(),
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = 1_015_000L,
            pollEndElapsedMs = 1_015_100L,
            httpStatus = 403,
            serverDateEpochMs = null,
            body = null
        )
        assertEquals(stop, auth403.decision)
        assertEquals(AssistanceFgsCoordinator.REASON_DEVICE_UNAUTHORIZED, auth403.stopReason)

        val badReq400 = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = tracker(),
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = 1_015_000L,
            pollEndElapsedMs = 1_015_100L,
            httpStatus = 400,
            serverDateEpochMs = null,
            body = null
        )
        assertEquals(stop, badReq400.decision)
        assertEquals(AssistanceFgsCoordinator.REASON_PROTOCOL_ERROR, badReq400.stopReason)

        val missingSession404 = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = tracker(),
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = 1_015_000L,
            pollEndElapsedMs = 1_015_100L,
            httpStatus = 404,
            serverDateEpochMs = null,
            body = null,
            httpMessage = "The session was not found."
        )
        assertEquals(stop, missingSession404.decision)
        assertEquals(AssistanceFgsCoordinator.REASON_SESSION_NOT_FOUND, missingSession404.stopReason)

        val stateMissingRoute = tracker(1_000_000L)
        val missingRouteBeforeDeadline = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = stateMissingRoute,
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = 1_015_000L,
            pollEndElapsedMs = 1_015_100L,
            httpStatus = 404,
            serverDateEpochMs = null,
            body = null,
            httpMessage = "The server returned HTTP 404."
        )
        assertEquals(keep, missingRouteBeforeDeadline.decision)

        val missingRouteAtDeadline = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = stateMissingRoute,
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = 1_090_000L,
            pollEndElapsedMs = 1_090_000L,
            httpStatus = 404,
            serverDateEpochMs = null,
            body = null,
            httpMessage = "The server returned HTTP 404."
        )
        assertEquals(stop, missingRouteAtDeadline.decision)
        assertEquals(AssistanceFgsCoordinator.REASON_ENDPOINT_UNAVAILABLE, missingRouteAtDeadline.stopReason)

        val malformed200 = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = tracker(),
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = 1_015_000L,
            pollEndElapsedMs = 1_015_100L,
            httpStatus = 200,
            serverDateEpochMs = null,
            body = null,
            httpMessage = "The server returned an unreadable response."
        )
        assertEquals(stop, malformed200.decision)
        assertEquals(AssistanceFgsCoordinator.REASON_PROTOCOL_ERROR, malformed200.stopReason)
    }

    @Test
    fun missingDateNeverResetsAnchorOrExtendsRepeatedUnrenewedLease() {
        val anchor = 1_000_000L
        val state = tracker(anchor)
        val sameLease = validActiveJson(leaseIso = "2026-12-02T12:01:30Z")

        for (offset in listOf(15_000L, 30_000L, 45_000L, 60_000L, 75_000L)) {
            val res = AssistanceFgsCoordinator.evaluateWatchdogPoll(
                state = state,
                currentGeneration = 10L,
                running = true,
                pollStartElapsedMs = anchor + offset,
                pollEndElapsedMs = anchor + offset + 100L,
                httpStatus = 200,
                serverDateEpochMs = null,
                body = sameLease
            )
            assertEquals(keep, res.decision)
            assertEquals(anchor + 90_000L, state.monotonicDeadlineElapsedMs)
        }

        // Reaching anchor + 90s fails closed even on valid 200 if lease was never renewed.
        val expired = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = state,
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = anchor + 90_000L,
            pollEndElapsedMs = anchor + 90_050L,
            httpStatus = 200,
            serverDateEpochMs = null,
            body = sameLease
        )
        assertEquals(stop, expired.decision)
        assertEquals(AssistanceFgsCoordinator.REASON_LEASE_EXPIRED, expired.stopReason)
    }

    @Test
    fun missingDateVerifiedRenewalAdvancesOnlyByVerifiedServerDelta() {
        val anchor = 1_000_000L
        val state = tracker(anchor)
        AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = state,
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = anchor + 15_000L,
            pollEndElapsedMs = anchor + 15_100L,
            httpStatus = 200,
            serverDateEpochMs = null,
            body = validActiveJson("2026-12-02T12:01:30Z")
        )
        val renewed = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = state,
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = anchor + 31_000L,
            pollEndElapsedMs = anchor + 31_100L,
            httpStatus = 200,
            serverDateEpochMs = null,
            body = validActiveJson("2026-12-02T12:02:00Z")
        )
        assertEquals(keep, renewed.decision)
        assertEquals(anchor + 120_000L, state.monotonicDeadlineElapsedMs)
    }

    @Test
    fun transientErrorsStayWithinExistingDeadlineThenStop() {
        val anchor = 1_000_000L
        val state = tracker(anchor)
        val before = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = state,
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = anchor + 60_000L,
            pollEndElapsedMs = anchor + 60_200L,
            httpStatus = -1,
            serverDateEpochMs = null,
            body = null
        )
        assertEquals(keep, before.decision)

        val after = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = state,
            currentGeneration = 10L,
            running = true,
            pollStartElapsedMs = anchor + 90_000L,
            pollEndElapsedMs = anchor + 90_000L,
            httpStatus = 503,
            serverDateEpochMs = null,
            body = null
        )
        assertEquals(stop, after.decision)
        assertEquals(AssistanceFgsCoordinator.REASON_LEASE_EXPIRED, after.stopReason)
    }

    @Test
    fun staleGenerationPollIsDiscardedWithoutStopping() {
        val state = tracker()
        val stale = AssistanceFgsCoordinator.evaluateWatchdogPoll(
            state = state,
            currentGeneration = 11L,
            running = true,
            pollStartElapsedMs = 1_015_000L,
            pollEndElapsedMs = 1_015_100L,
            httpStatus = 401,
            serverDateEpochMs = null,
            body = null
        )
        assertEquals(keep, stale.decision)
    }

    @Test
    fun steadyStateHeartbeatTimeoutStopsAt45Seconds() {
        val lastHeartbeat = 500_000L
        assertEquals(
            keep,
            AssistanceFgsCoordinator.captureWatchdogAction(
                running = true,
                startedAtElapsed = 490_000L,
                lastHeartbeatAtElapsed = lastHeartbeat,
                receivedFirstHeartbeat = true,
                nowElapsed = lastHeartbeat + AssistanceFgsCoordinator.CAPTURE_HEARTBEAT_TIMEOUT_MS
            )
        )
        assertEquals(
            stop,
            AssistanceFgsCoordinator.captureWatchdogAction(
                running = true,
                startedAtElapsed = 490_000L,
                lastHeartbeatAtElapsed = lastHeartbeat,
                receivedFirstHeartbeat = true,
                nowElapsed = lastHeartbeat + AssistanceFgsCoordinator.CAPTURE_HEARTBEAT_TIMEOUT_MS + 1L
            )
        )
    }

    @Test
    fun isCaptureHealthyRemainsFalseBeforeFirstHeartbeat() {
        assertFalse(AssistanceFgsCoordinator.isCaptureHealthy)
    }
}
