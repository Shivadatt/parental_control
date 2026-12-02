package com.parentcontrol.parent_control

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/** Bridges background services to the Dart EventChannel on the platform thread. */
object NativeEventBus {
    private val handler = Handler(Looper.getMainLooper())

    @Volatile
    private var sink: EventChannel.EventSink? = null

    fun attach(newSink: EventChannel.EventSink?) {
        sink = newSink
    }

    fun detach() {
        sink = null
    }

    fun emit(event: Map<String, Any?>) {
        handler.post {
            sink?.success(event)
        }
    }

    /** Pure builder for canonical D07/D08 assistance events, unit-testable on the JVM. */
    fun buildAssistanceEventPayload(
        type: String,
        sessionId: String?,
        kind: String,
        reason: String? = null,
        generation: Long = 0L,
        requiresServerTermination: Boolean = false
    ): Map<String, Any?> = linkedMapOf(
        "type" to type,
        "sessionId" to sessionId,
        "kind" to kind,
        "reason" to reason,
        "generation" to generation,
        "requiresServerTermination" to requiresServerTermination
    )

    fun emitLocation(fix: LiveFix) {
        emit(
            mapOf(
                "type" to "location_update",
                "fix" to mapOf(
                    "lat" to fix.lat,
                    "lng" to fix.lng,
                    "accuracyM" to fix.accuracyM,
                    "timestampMillis" to fix.timestampMillis,
                    "isMock" to fix.isMock,
                    "source" to fix.source
                )
            )
        )
    }

    fun emitServiceStatus(running: Boolean, lastError: String?) {
        emit(
            mapOf(
                "type" to "service_status",
                "running" to running,
                "lastError" to lastError
            )
        )
    }

    fun emitCommand(commandId: String, commandType: String, status: String) {
        emit(
            mapOf(
                "type" to "command",
                "commandId" to commandId,
                "commandType" to commandType,
                "status" to status
            )
        )
    }

    fun emitAssistanceStarted(sessionId: String?, kind: String, generation: Long) {
        emit(
            buildAssistanceEventPayload(
                type = "assistance_started",
                sessionId = sessionId,
                kind = kind,
                generation = generation
            )
        )
    }

    fun emitAssistanceStartFailed(
        reason: String,
        kind: String,
        sessionId: String? = null,
        generation: Long = 0L
    ) {
        emit(
            buildAssistanceEventPayload(
                type = "assistance_start_failed",
                sessionId = sessionId,
                kind = kind,
                reason = reason,
                generation = generation
            )
        )
    }

    fun emitAssistanceStopped(
        reason: String,
        sessionId: String?,
        kind: String,
        generation: Long,
        requiresServerTermination: Boolean = false
    ) {
        emit(
            buildAssistanceEventPayload(
                type = "assistance_stopped",
                sessionId = sessionId,
                kind = kind,
                reason = reason,
                generation = generation,
                requiresServerTermination = requiresServerTermination
            )
        )
    }

    fun emitAssistanceDetached(
        reason: String,
        sessionId: String?,
        kind: String,
        generation: Long
    ) {
        emit(
            buildAssistanceEventPayload(
                type = "assistance_detached",
                sessionId = sessionId,
                kind = kind,
                reason = reason,
                generation = generation
            )
        )
    }

    /** Authoritative confirmation that the microphone foreground service runs. */
    fun emitAudioAssistanceStarted(sessionId: String?, generation: Long = 0L) {
        emitAssistanceStarted(sessionId, "audio", generation)
    }

    /** The service did not start; [reason] is machine-readable. */
    fun emitAudioAssistanceStartFailed(
        reason: String,
        sessionId: String? = null,
        generation: Long = 0L
    ) {
        emitAssistanceStartFailed(reason, "audio", sessionId, generation)
    }

    fun emitAudioAssistanceStopped(
        reason: String,
        sessionId: String? = null,
        generation: Long = 0L,
        requiresServerTermination: Boolean = false
    ) {
        emitAssistanceStopped(
            reason = reason,
            sessionId = sessionId,
            kind = "audio",
            generation = generation,
            requiresServerTermination = requiresServerTermination
        )
    }

    /** Non-terminal detach while UI was swiped from Recents. */
    fun emitAudioAssistanceDetached(
        reason: String,
        sessionId: String?,
        generation: Long = 0L
    ) {
        emitAssistanceDetached(reason, sessionId, "audio", generation)
    }
}
