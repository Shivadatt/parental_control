package com.parentcontrol.parent_control

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AssistanceTrackLivenessTest {

    @Test
    fun audioRequiresAudioLiveAndVideoRequiresBothTracksWithNoSilentDowngrade() {
        assertTrue(
            AssistanceFgsCoordinator.isRequiredTracksLive(
                kind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                audioTrackLive = true,
                videoTrackLive = false
            )
        )
        assertFalse(
            AssistanceFgsCoordinator.isRequiredTracksLive(
                kind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                audioTrackLive = false,
                videoTrackLive = true
            )
        )
        assertTrue(
            AssistanceFgsCoordinator.isRequiredTracksLive(
                kind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                audioTrackLive = true,
                videoTrackLive = true
            )
        )
        assertFalse(
            AssistanceFgsCoordinator.isRequiredTracksLive(
                kind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                audioTrackLive = true,
                videoTrackLive = false
            )
        )
        assertFalse(
            AssistanceFgsCoordinator.isRequiredTracksLive(
                kind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                audioTrackLive = false,
                videoTrackLive = true
            )
        )
    }

    @Test
    fun missingOrMalformedHeartbeatFieldsFailClosedWithReject() {
        // Missing sessionId
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.REJECT,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                activeGeneration = 5L,
                lastAcceptedSequence = 0L,
                requestedSessionId = " ",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                requestedGeneration = 5L,
                requestedSequence = 1L,
                audioTrackLive = true,
                videoTrackLive = true,
                invalidate = false
            )
        )
        // Missing generation or non-positive generation
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.REJECT,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                activeGeneration = 5L,
                lastAcceptedSequence = 0L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                requestedGeneration = null,
                requestedSequence = 1L,
                audioTrackLive = true,
                videoTrackLive = null,
                invalidate = false
            )
        )
        // Missing videoTrackLive for Video session fails closed without renewing
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.REJECT,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                activeGeneration = 5L,
                lastAcceptedSequence = 0L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                requestedGeneration = 5L,
                requestedSequence = 1L,
                audioTrackLive = true,
                videoTrackLive = null,
                invalidate = false
            )
        )
    }

    @Test
    fun strictGenerationModalityAndMonotonicSequenceValidation() {
        // Old generation cannot authorize current session
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.REJECT,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                activeGeneration = 6L,
                lastAcceptedSequence = 0L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                requestedGeneration = 5L,
                requestedSequence = 1L,
                audioTrackLive = true,
                videoTrackLive = null,
                invalidate = false
            )
        )
        // Duplicate or out-of-order sequence is rejected
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.REJECT,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                activeGeneration = 6L,
                lastAcceptedSequence = 3L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                requestedGeneration = 6L,
                requestedSequence = 3L,
                audioTrackLive = true,
                videoTrackLive = null,
                invalidate = false
            )
        )
        // Mismatched modality is rejected
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.REJECT,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                activeGeneration = 6L,
                lastAcceptedSequence = 3L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                requestedGeneration = 6L,
                requestedSequence = 4L,
                audioTrackLive = true,
                videoTrackLive = true,
                invalidate = false
            )
        )
    }

    @Test
    fun explicitTrackLossOrInvalidationTerminatesImmediatelyWhenValidated() {
        // Video with audio healthy but video disabled/lost -> TERMINATE_CAPTURE_LOST
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.TERMINATE_CAPTURE_LOST,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                activeGeneration = 7L,
                lastAcceptedSequence = 2L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.VIDEO,
                requestedGeneration = 7L,
                requestedSequence = 3L,
                audioTrackLive = true,
                videoTrackLive = false,
                invalidate = false
            )
        )
        // Explicit invalidate with valid session/kind/gen/seq -> TERMINATE_CAPTURE_LOST
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.TERMINATE_CAPTURE_LOST,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                activeGeneration = 7L,
                lastAcceptedSequence = 2L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                requestedGeneration = 7L,
                requestedSequence = 3L,
                audioTrackLive = false,
                videoTrackLive = null,
                invalidate = true
            )
        )
        // Stale generation cannot trigger invalidation of a newer session
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.REJECT,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = true,
                activeSessionId = "s-1",
                activeKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                activeGeneration = 8L,
                lastAcceptedSequence = 1L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                requestedGeneration = 7L,
                requestedSequence = 2L,
                audioTrackLive = false,
                videoTrackLive = null,
                invalidate = true
            )
        )
        // Terminal/stopped session rejects all heartbeats
        assertEquals(
            AssistanceFgsCoordinator.HeartbeatDecision.REJECT,
            AssistanceFgsCoordinator.evaluateCaptureHeartbeat(
                running = false,
                activeSessionId = null,
                activeKind = null,
                activeGeneration = 8L,
                lastAcceptedSequence = 0L,
                requestedSessionId = "s-1",
                requestedKind = AssistanceFgsCoordinator.ModalityKind.AUDIO,
                requestedGeneration = 8L,
                requestedSequence = 1L,
                audioTrackLive = true,
                videoTrackLive = null,
                invalidate = false
            )
        )
    }
}
