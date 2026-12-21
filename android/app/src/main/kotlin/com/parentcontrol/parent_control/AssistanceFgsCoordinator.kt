package com.parentcontrol.parent_control

import android.app.ActivityManager
import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

/**
 * Shared pure state-machine + runtime lifecycle coordinator for
 * [AudioAssistanceService] and [VideoAssistanceService].
 *
 * Enforces:
 * - Single active session + cross-service mutual exclusion (Audio vs Video).
 * - Mandatory notification channel creation BEFORE importance/enabled preflight.
 * - Camera + Microphone permissions required for Video (zero silent downgrade).
 * - Immediate hardware/FGS stop on Notification Stop + persistent pendingChildStop.
 * - Monotonic SystemClock.elapsedRealtime() lease tracking (zero System.currentTimeMillis()).
 * - Bounded WakeLock with renewal and clean release on teardown.
 */
object AssistanceFgsCoordinator {
    enum class ModalityKind(val wireName: String) {
        AUDIO("audio"),
        VIDEO("video");

        companion object {
            fun fromWire(raw: String?): ModalityKind? = when (raw?.trim()?.lowercase(Locale.ROOT)) {
                "audio" -> AUDIO
                "video" -> VIDEO
                else -> null
            }
        }
    }

    enum class WatchdogDecision { KEEP_RUNNING, STOP }

    enum class HeartbeatDecision { ACCEPT, REJECT, TERMINATE_CAPTURE_LOST }

    enum class StartDisposition { START, ALREADY_RUNNING, BUSY_OTHER_SESSION }

    enum class WatchdogPhase { UNCONFIRMED, ACCEPTED, ACTIVE }

    data class LeaseTrackerState(
        val sessionGeneration: Long,
        val expectedSessionId: String,
        val expectedKind: ModalityKind,
        val fallbackAnchorElapsedMs: Long,
        var observedPhase: WatchdogPhase = WatchdogPhase.UNCONFIRMED,
        var lastServerDeadlineEpochMs: Long? = null,
        var monotonicDeadlineElapsedMs: Long = fallbackAnchorElapsedMs + INITIAL_UNCONFIRMED_WINDOW_MS
    )

    data class PollDecision(
        val decision: WatchdogDecision,
        val stopReason: String? = null
    )

    data class ServiceBindingSpec(
        val kind: ModalityKind,
        val serviceClass: Class<out Service>,
        val channelId: String,
        val channelNameRes: Int,
        val channelDescriptionRes: Int,
        val notificationId: Int,
        val fgsTypeMask: Int,
        val wakeLockTag: String
    )

    const val EXTRA_SESSION_ID = "sessionId"
    const val REASON_PERMISSION_DENIED = "permission_denied"
    const val REASON_NOTIFICATION_PERMISSION_REQUIRED = "notification_permission_required"
    const val REASON_BACKGROUND_RESTRICTED = "background_restricted"
    const val REASON_START_FOREGROUND_FAILED = "start_foreground_failed"
    const val REASON_START_FOREGROUND_SERVICE_FAILED = "start_foreground_service_failed"
    const val REASON_SESSION_MISMATCH = "session_mismatch"
    const val REASON_CAPTURE_LOST = "capture_lost"
    const val REASON_TASK_REMOVED_ACTIVE = "task_removed_active"
    const val REASON_SESSION_ENDED_BY_PARENT = "session_ended_by_parent"
    const val REASON_LEASE_EXPIRED = "lease_expired"
    const val REASON_DEVICE_UNAUTHORIZED = "device_unauthorized"
    const val REASON_SESSION_NOT_FOUND = "session_not_found"
    const val REASON_ENDPOINT_UNAVAILABLE = "endpoint_unavailable"
    const val REASON_PROTOCOL_ERROR = "protocol_error"
    const val REASON_CHILD_STOPPED = "child_stopped"
    const val REASON_SERVICE_DESTROYED = "service_destroyed"

    const val SESSION_STATE_FUNCTION = "device-session-state"
    const val PERMISSION_CHECK_INTERVAL_MS = 5_000L
    const val SESSION_WATCHDOG_INTERVAL_MS = 15_000L
    const val CAPTURE_WATCH_INTERVAL_MS = 15_000L
    const val CAPTURE_STARTUP_GRACE_MS = 20_000L
    const val CAPTURE_HEARTBEAT_TIMEOUT_MS = 45_000L
    const val INITIAL_UNCONFIRMED_WINDOW_MS = 90_000L
    const val MAX_ACTIVE_LEASE_MS = 90_000L
    const val MAX_ACCEPTED_WINDOW_MS = 120_000L
    const val WAKE_LOCK_TIMEOUT_MS = 120_000L

    private val OPEN_SESSION_STATUSES = setOf("accepted", "active")
    private val inMemoryGeneration = AtomicLong(0L)

    @Volatile
    var isRunning: Boolean = false
        private set

    @Volatile
    var activeSessionId: String? = null
        private set

    @Volatile
    var activeKind: ModalityKind? = null
        private set

    @Volatile
    var activeGeneration: Long = 0L
        private set

    @Volatile
    var lastError: String? = null
        private set

    @Volatile
    var startedAtElapsedMs: Long = 0L
        private set

    @Volatile
    var lastCaptureHeartbeatAt: Long = 0L
        private set

    @Volatile
    var receivedFirstCaptureHeartbeat: Boolean = false
        private set

    @Volatile
    var lastHeartbeatSequence: Long = 0L
        private set

    @Volatile
    var audioTrackLive: Boolean = false
        private set

    @Volatile
    var videoTrackLive: Boolean = false
        private set

    @Volatile
    private var stopRequested: Boolean = false

    @Volatile
    private var leaseTrackerState: LeaseTrackerState? = null

    private val stateLock = Any()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var sessionWatchdog: ScheduledExecutorService? = null
    private var activeService: Service? = null
    private var activeSpec: ServiceBindingSpec? = null
    private var lastStartId: Int = 0
    private var activePermissionCheck: Runnable? = null
    private var activeCaptureCheck: Runnable? = null

    val isCaptureHealthy: Boolean
        get() {
            val last = lastCaptureHeartbeatAt
            val kind = activeKind ?: return false
            return isRunning &&
                receivedFirstCaptureHeartbeat &&
                last > 0L &&
                isRequiredTracksLive(kind, audioTrackLive, videoTrackLive) &&
                SystemClock.elapsedRealtime() - last <= CAPTURE_HEARTBEAT_TIMEOUT_MS
        }

    val captureHeartbeatAgeMs: Long?
        get() {
            val last = lastCaptureHeartbeatAt
            if (!receivedFirstCaptureHeartbeat || last <= 0L) return null
            return SystemClock.elapsedRealtime() - last
        }

    /**
     * Pure P4-02 modality health gate: Audio requires Audio live; Video requires
     * both Audio and Video live with no silent Video-to-Audio downgrade.
     */
    fun isRequiredTracksLive(
        kind: ModalityKind,
        audioTrackLive: Boolean,
        videoTrackLive: Boolean
    ): Boolean = when (kind) {
        ModalityKind.AUDIO -> audioTrackLive
        ModalityKind.VIDEO -> audioTrackLive && videoTrackLive
    }

    /**
     * Pure fail-closed evaluation of a Dart-to-native capture heartbeat.
     * Validates running state, session ID, modality, generation, strictly
     * increasing sequence, explicit invalidation, and required track health.
     */
    fun evaluateCaptureHeartbeat(
        running: Boolean,
        activeSessionId: String?,
        activeKind: ModalityKind?,
        activeGeneration: Long,
        lastAcceptedSequence: Long,
        requestedSessionId: String?,
        requestedKind: ModalityKind?,
        requestedGeneration: Long?,
        requestedSequence: Long?,
        audioTrackLive: Boolean?,
        videoTrackLive: Boolean?,
        invalidate: Boolean
    ): HeartbeatDecision {
        if (!running) return HeartbeatDecision.REJECT
        val expectedSid = activeSessionId?.trim().orEmpty()
        val actualSid = requestedSessionId?.trim().orEmpty()
        if (expectedSid.isEmpty() || actualSid.isEmpty() || actualSid != expectedSid) {
            return HeartbeatDecision.REJECT
        }
        if (activeKind == null || requestedKind == null || requestedKind != activeKind) {
            return HeartbeatDecision.REJECT
        }
        if (activeGeneration <= 0L ||
            requestedGeneration == null ||
            requestedGeneration <= 0L ||
            requestedGeneration != activeGeneration
        ) {
            return HeartbeatDecision.REJECT
        }
        if (requestedSequence == null ||
            requestedSequence <= 0L ||
            requestedSequence <= lastAcceptedSequence
        ) {
            return HeartbeatDecision.REJECT
        }
        if (invalidate) {
            return HeartbeatDecision.TERMINATE_CAPTURE_LOST
        }
        if (audioTrackLive == null) {
            return HeartbeatDecision.REJECT
        }
        if (activeKind == ModalityKind.VIDEO && videoTrackLive == null) {
            return HeartbeatDecision.REJECT
        }
        if (!isRequiredTracksLive(activeKind, audioTrackLive, videoTrackLive ?: false)) {
            return HeartbeatDecision.TERMINATE_CAPTURE_LOST
        }
        return HeartbeatDecision.ACCEPT
    }

    /**
     * Pure start disposition enforcing same-(sessionId, kind) idempotence and
     * cross-modality mutual exclusion.
     */
    fun startDisposition(
        running: Boolean,
        currentSessionId: String?,
        currentKind: ModalityKind?,
        requestedSessionId: String?,
        requestedKind: ModalityKind
    ): StartDisposition {
        if (!running) return StartDisposition.START
        if (currentKind != null && currentKind != requestedKind) {
            return StartDisposition.BUSY_OTHER_SESSION
        }
        val current = currentSessionId?.trim().orEmpty()
        val requested = requestedSessionId?.trim().orEmpty()
        if (requested.isEmpty() || current.isEmpty()) {
            return StartDisposition.ALREADY_RUNNING
        }
        return if (current == requested) {
            StartDisposition.ALREADY_RUNNING
        } else {
            StartDisposition.BUSY_OTHER_SESSION
        }
    }

    fun stopTargetsOtherSession(
        currentSessionId: String?,
        currentKind: ModalityKind?,
        stopSessionId: String?,
        stopKind: ModalityKind?
    ): Boolean {
        if (currentKind != null && stopKind != null && currentKind != stopKind) {
            return true
        }
        val current = currentSessionId?.trim().orEmpty()
        val requested = stopSessionId?.trim().orEmpty()
        if (current.isEmpty() || requested.isEmpty()) return false
        return current != requested
    }

    /**
     * Pure preflight start gate shared across API 30-37:
     * - Microphone required for both Audio and Video.
     * - Camera ALSO required for Video (no silent Video-to-Audio downgrade).
     * - Notifications enabled required across ALL API versions (OD-D07-02).
     */
    fun startBlockReason(
        kind: ModalityKind,
        microphoneGranted: Boolean,
        cameraGranted: Boolean,
        notificationsEnabled: Boolean
    ): String? = when {
        !microphoneGranted -> REASON_PERMISSION_DENIED
        kind == ModalityKind.VIDEO && !cameraGranted -> REASON_PERMISSION_DENIED
        !notificationsEnabled -> REASON_NOTIFICATION_PERMISSION_REQUIRED
        else -> null
    }

    fun captureWatchdogAction(
        running: Boolean,
        startedAtElapsed: Long,
        lastHeartbeatAtElapsed: Long,
        receivedFirstHeartbeat: Boolean,
        nowElapsed: Long
    ): WatchdogDecision {
        if (!running) return WatchdogDecision.KEEP_RUNNING
        if (!receivedFirstHeartbeat) {
            if (startedAtElapsed <= 0L) return WatchdogDecision.KEEP_RUNNING
            return if (nowElapsed - startedAtElapsed > CAPTURE_STARTUP_GRACE_MS) {
                WatchdogDecision.STOP
            } else {
                WatchdogDecision.KEEP_RUNNING
            }
        }
        if (lastHeartbeatAtElapsed <= 0L) return WatchdogDecision.KEEP_RUNNING
        return if (nowElapsed - lastHeartbeatAtElapsed > CAPTURE_HEARTBEAT_TIMEOUT_MS) {
            WatchdogDecision.STOP
        } else {
            WatchdogDecision.KEEP_RUNNING
        }
    }

    fun sessionStatusIsOpen(status: String?): Boolean {
        val normalized = status?.trim()?.lowercase(Locale.ROOT) ?: return false
        return normalized in OPEN_SESSION_STATUSES
    }

    /**
     * Pure monotonic lease evaluation (AV-02.15 REV-D07-03).
     * Never accesses System.currentTimeMillis().
     */
    fun evaluateWatchdogPoll(
        state: LeaseTrackerState,
        currentGeneration: Long,
        running: Boolean,
        pollStartElapsedMs: Long,
        pollEndElapsedMs: Long,
        httpStatus: Int,
        serverDateEpochMs: Long?,
        body: JSONObject?,
        httpMessage: String? = null
    ): PollDecision {
        if (!running || state.sessionGeneration != currentGeneration) {
            return PollDecision(WatchdogDecision.KEEP_RUNNING)
        }
        val rttMs = (pollEndElapsedMs - pollStartElapsedMs).coerceAtLeast(0L)

        // All non-429 4xx responses are fail-closed, with distinct reasons for
        // auth, malformed request, missing session, and missing route (bounded).
        if (httpStatus in 400..499 && httpStatus != 429) {
            return when (httpStatus) {
                401, 403 -> PollDecision(WatchdogDecision.STOP, REASON_DEVICE_UNAUTHORIZED)
                400 -> PollDecision(WatchdogDecision.STOP, REASON_PROTOCOL_ERROR)
                404 -> {
                    val isMissingSession =
                        httpMessage?.contains("session_not_found", ignoreCase = true) == true ||
                            httpMessage?.contains("session was not found", ignoreCase = true) == true
                    if (isMissingSession) {
                        PollDecision(WatchdogDecision.STOP, REASON_SESSION_NOT_FOUND)
                    } else if (pollEndElapsedMs >= state.monotonicDeadlineElapsedMs) {
                        PollDecision(WatchdogDecision.STOP, REASON_ENDPOINT_UNAVAILABLE)
                    } else {
                        PollDecision(WatchdogDecision.KEEP_RUNNING)
                    }
                }
                else -> PollDecision(WatchdogDecision.STOP, REASON_SESSION_ENDED_BY_PARENT)
            }
        }

        // Transient network / 429 / 5xx errors stay strictly within existing deadline.
        if (httpStatus == -1 || httpStatus == 429 || httpStatus >= 500) {
            return if (pollEndElapsedMs >= state.monotonicDeadlineElapsedMs) {
                PollDecision(WatchdogDecision.STOP, REASON_LEASE_EXPIRED)
            } else {
                PollDecision(WatchdogDecision.KEEP_RUNNING)
            }
        }

        if (httpStatus in 200..299 && body == null) {
            return PollDecision(WatchdogDecision.STOP, REASON_PROTOCOL_ERROR)
        }

        if (httpStatus !in 200..299 || body == null) {
            return PollDecision(WatchdogDecision.STOP, REASON_SESSION_ENDED_BY_PARENT)
        }

        val sid = body.optString("session_id", "").trim()
        val kindStr = body.optString("kind", "").trim().lowercase(Locale.ROOT)
        val status = body.optString("status", "").trim().lowercase(Locale.ROOT)
        val sessionOpen = body.has("session_open") &&
            !body.isNull("session_open") &&
            body.optBoolean("session_open", false)

        if (sid != state.expectedSessionId || kindStr != state.expectedKind.wireName) {
            return PollDecision(WatchdogDecision.STOP, REASON_SESSION_MISMATCH)
        }
        if (!sessionOpen || !sessionStatusIsOpen(status)) {
            return PollDecision(WatchdogDecision.STOP, REASON_SESSION_ENDED_BY_PARENT)
        }

        val maxCapMs = if (status == "active") MAX_ACTIVE_LEASE_MS else MAX_ACCEPTED_WINDOW_MS
        val isoField = if (status == "active") "lease_expires_at" else "expires_at"
        val newServerDeadlineMs = parseUtcIsoMillisOrNull(
            if (body.isNull(isoField)) null else body.optString(isoField, "")
        ) ?: return PollDecision(WatchdogDecision.STOP, REASON_LEASE_EXPIRED)

        val prevServerDeadlineMs = state.lastServerDeadlineEpochMs
        if (prevServerDeadlineMs != null && newServerDeadlineMs < prevServerDeadlineMs) {
            return PollDecision(WatchdogDecision.STOP, REASON_LEASE_EXPIRED)
        }

        val enteredActive = state.observedPhase != WatchdogPhase.ACTIVE && status == "active"
        val firstAccepted = state.observedPhase == WatchdogPhase.UNCONFIRMED && status == "accepted"
        val verifiedRenewal = prevServerDeadlineMs != null && newServerDeadlineMs > prevServerDeadlineMs

        if (serverDateEpochMs != null && serverDateEpochMs > 0L) {
            val rawRemainingMs = newServerDeadlineMs - serverDateEpochMs - rttMs
            if (rawRemainingMs <= 0L) {
                return PollDecision(WatchdogDecision.STOP, REASON_LEASE_EXPIRED)
            }
            val boundedMs = rawRemainingMs.coerceAtMost(maxCapMs)
            val dateDeadline = pollStartElapsedMs + boundedMs
            state.monotonicDeadlineElapsedMs = if (
                verifiedRenewal || enteredActive || prevServerDeadlineMs == null
            ) {
                dateDeadline
            } else {
                minOf(state.monotonicDeadlineElapsedMs, dateDeadline)
            }
        } else {
            when {
                firstAccepted -> {
                    state.monotonicDeadlineElapsedMs =
                        state.fallbackAnchorElapsedMs + MAX_ACCEPTED_WINDOW_MS
                }
                enteredActive -> {
                    state.monotonicDeadlineElapsedMs = minOf(
                        state.fallbackAnchorElapsedMs + MAX_ACCEPTED_WINDOW_MS + MAX_ACTIVE_LEASE_MS,
                        pollStartElapsedMs + MAX_ACTIVE_LEASE_MS
                    )
                }
                verifiedRenewal -> {
                    val advanceMs = (newServerDeadlineMs - prevServerDeadlineMs!!).coerceIn(0L, maxCapMs)
                    state.monotonicDeadlineElapsedMs = minOf(
                        state.monotonicDeadlineElapsedMs + advanceMs,
                        pollStartElapsedMs + maxCapMs
                    )
                }
                else -> {
                    // Repeated identical unrenewed lease or missing Date on initial active poll:
                    // keep existing fallback-anchored deadline untouched.
                }
            }
        }

        state.observedPhase = if (status == "active") WatchdogPhase.ACTIVE else WatchdogPhase.ACCEPTED
        state.lastServerDeadlineEpochMs = newServerDeadlineMs

        return if (pollEndElapsedMs >= state.monotonicDeadlineElapsedMs) {
            PollDecision(WatchdogDecision.STOP, REASON_LEASE_EXPIRED)
        } else {
            PollDecision(WatchdogDecision.KEEP_RUNNING)
        }
    }

    /** Parses RFC-3339 / ISO-8601 UTC timestamps across API 24-37 and pure JVM tests. */
    fun parseUtcIsoMillisOrNull(raw: String?): Long? {
        val trimmed = raw?.trim().orEmpty()
        if (trimmed.isEmpty()) return null
        val normalized = normalizeIsoTimestamp(trimmed) ?: return null
        val patterns = listOf(
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
            "yyyy-MM-dd'T'HH:mm:ssZ"
        )
        for (pattern in patterns) {
            try {
                val parser = SimpleDateFormat(pattern, Locale.US).apply {
                    isLenient = false
                    timeZone = TimeZone.getTimeZone("UTC")
                }
                val parsed = parser.parse(normalized)
                if (parsed != null) return parsed.time
            } catch (_: Exception) {
            }
        }
        return null
    }

    private fun normalizeIsoTimestamp(value: String): String? {
        val withUtc = if (value.endsWith("Z", ignoreCase = true)) {
            value.dropLast(1) + "+0000"
        } else {
            value.replace(Regex("([+-]\\d{2}):(\\d{2})$"), "$1$2")
        }
        val dotIndex = withUtc.indexOf('.')
        if (dotIndex < 0) return withUtc
        val tzIndex = withUtc.indexOfAny(charArrayOf('+', '-'), startIndex = dotIndex)
        if (tzIndex < 0) return null
        val fraction = withUtc.substring(dotIndex + 1, tzIndex)
        if (fraction.isEmpty() || !fraction.all { it.isDigit() }) return null
        val millis = fraction.padEnd(3, '0').take(3)
        return withUtc.substring(0, dotIndex + 1) + millis + withUtc.substring(tzIndex)
    }

    fun requestStart(
        context: Context,
        spec: ServiceBindingSpec,
        sessionId: String?
    ): Boolean {
        val currentGen = activeGeneration
        when (startDisposition(isRunning, activeSessionId, activeKind, sessionId, spec.kind)) {
            StartDisposition.ALREADY_RUNNING -> {
                lastError = null
                return true
            }
            StartDisposition.BUSY_OTHER_SESSION -> {
                lastError = REASON_SESSION_MISMATCH
                NativeEventBus.emitAssistanceStartFailed(
                    reason = REASON_SESSION_MISMATCH,
                    kind = spec.kind.wireName,
                    sessionId = sessionId,
                    generation = currentGen
                )
                return false
            }
            StartDisposition.START -> Unit
        }

        ensureChannel(context, spec)
        val block = startBlockReason(
            kind = spec.kind,
            microphoneGranted = NativePermissions.hasMicrophone(context),
            cameraGranted = NativePermissions.hasCamera(context),
            notificationsEnabled = NativePermissions.areNotificationsEnabledForFgs(context, spec.channelId)
        )
        if (block != null) {
            lastError = block
            return false
        }

        if (isBackgroundStartRestricted(context)) {
            lastError = REASON_BACKGROUND_RESTRICTED
            NativeEventBus.emitAssistanceStartFailed(
                reason = REASON_BACKGROUND_RESTRICTED,
                kind = spec.kind.wireName,
                sessionId = sessionId,
                generation = currentGen
            )
            return false
        }

        return try {
            stopRequested = false
            val intent = Intent(context, spec.serviceClass).apply {
                if (sessionId != null) putExtra(EXTRA_SESSION_ID, sessionId)
            }
            ContextCompat.startForegroundService(context, intent)
            true
        } catch (error: Exception) {
            lastError = if (
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                error is ForegroundServiceStartNotAllowedException
            ) {
                REASON_BACKGROUND_RESTRICTED
            } else {
                REASON_START_FOREGROUND_SERVICE_FAILED
            }
            false
        }
    }

    fun isBackgroundStartRestricted(
        sdkInt: Int,
        appProcessImportance: Int
    ): Boolean =
        sdkInt >= Build.VERSION_CODES.S &&
            appProcessImportance > ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND

    private fun isBackgroundStartRestricted(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        return try {
            val info = ActivityManager.RunningAppProcessInfo()
            ActivityManager.getMyMemoryState(info)
            isBackgroundStartRestricted(Build.VERSION.SDK_INT, info.importance)
        } catch (_: Exception) {
            false
        }
    }

    fun requestStop(context: Context, serviceClass: Class<out Service>) {
        stopRequested = true
        try {
            context.stopService(Intent(context, serviceClass))
        } catch (_: Exception) {
        }
    }

    fun stopAll(context: Context) {
        stopRequested = true
        requestStop(context, AudioAssistanceService::class.java)
        requestStop(context, VideoAssistanceService::class.java)
    }

    fun noteCaptureHeartbeat(
        sessionId: String?,
        kind: ModalityKind? = null,
        generation: Long? = null,
        sequence: Long? = null,
        audioTrackLive: Boolean? = null,
        videoTrackLive: Boolean? = null,
        invalidate: Boolean = false
    ): Boolean {
        var terminateService: Service? = null
        var terminateSpec: ServiceBindingSpec? = null
        val accepted: Boolean
        synchronized(stateLock) {
            val decision = evaluateCaptureHeartbeat(
                running = isRunning,
                activeSessionId = activeSessionId,
                activeKind = activeKind,
                activeGeneration = activeGeneration,
                lastAcceptedSequence = lastHeartbeatSequence,
                requestedSessionId = sessionId,
                requestedKind = kind,
                requestedGeneration = generation,
                requestedSequence = sequence,
                audioTrackLive = audioTrackLive,
                videoTrackLive = videoTrackLive,
                invalidate = invalidate
            )
            when (decision) {
                HeartbeatDecision.ACCEPT -> {
                    lastCaptureHeartbeatAt = SystemClock.elapsedRealtime()
                    receivedFirstCaptureHeartbeat = true
                    lastHeartbeatSequence = sequence!!
                    this.audioTrackLive = audioTrackLive == true
                    this.videoTrackLive = (activeKind == ModalityKind.VIDEO) && (videoTrackLive == true)
                    renewWakeLock(activeSpec)
                    accepted = true
                }
                HeartbeatDecision.TERMINATE_CAPTURE_LOST -> {
                    this.audioTrackLive = audioTrackLive == true
                    this.videoTrackLive = (activeKind == ModalityKind.VIDEO) && (videoTrackLive == true)
                    terminateService = activeService
                    terminateSpec = activeSpec
                    accepted = false
                }
                HeartbeatDecision.REJECT -> {
                    accepted = false
                }
            }
        }
        val svc = terminateService
        val spec = terminateSpec
        if (svc != null && spec != null) {
            if (Looper.myLooper() == Looper.getMainLooper()) {
                stopWithReason(svc, spec, REASON_CAPTURE_LOST)
            } else {
                mainHandler.post {
                    if (activeService === svc && isRunning) {
                        stopWithReason(svc, spec, REASON_CAPTURE_LOST)
                    }
                }
            }
        }
        return accepted
    }

    fun acknowledgeChildStop(context: Context, sessionId: String?, generation: Long?): Boolean {
        return try {
            SecureStore.get(context.applicationContext).clearPendingChildStop(sessionId, generation)
        } catch (_: Exception) {
            false
        }
    }

    fun statusSnapshot(context: Context): Map<String, Any?> {
        val pending = try {
            SecureStore.get(context.applicationContext).pendingChildStop()
        } catch (_: Exception) {
            null
        }
        return mapOf(
            "isRunning" to isRunning,
            "activeSessionId" to activeSessionId,
            "activeKind" to activeKind?.wireName,
            "generation" to activeGeneration,
            "lastError" to lastError,
            "captureHealthy" to isCaptureHealthy,
            "captureHeartbeatAgeMs" to captureHeartbeatAgeMs,
            "pendingChildStopSessionId" to pending?.sessionId,
            "pendingChildStopKind" to pending?.kind,
            "pendingChildStopGeneration" to pending?.generation
        )
    }

    fun handleServiceStartCommand(
        service: Service,
        spec: ServiceBindingSpec,
        intent: Intent?,
        startId: Int,
        notificationBuilder: (Service, String?) -> Notification
    ): Int {
        lastStartId = maxOf(lastStartId, startId)
        val requestedSessionId = intent?.getStringExtra(EXTRA_SESSION_ID)?.trim()?.takeIf { it.isNotEmpty() }

        when (startDisposition(isRunning, activeSessionId, activeKind, requestedSessionId, spec.kind)) {
            StartDisposition.ALREADY_RUNNING -> {
                if (activeSessionId.isNullOrEmpty() && requestedSessionId != null) {
                    activeSessionId = requestedSessionId
                }
                lastError = null
                NativeEventBus.emitAssistanceStarted(
                    sessionId = activeSessionId,
                    kind = spec.kind.wireName,
                    generation = activeGeneration
                )
                return Service.START_NOT_STICKY
            }
            StartDisposition.BUSY_OTHER_SESSION -> {
                lastError = REASON_SESSION_MISMATCH
                NativeEventBus.emitAssistanceStartFailed(
                    reason = REASON_SESSION_MISMATCH,
                    kind = spec.kind.wireName,
                    sessionId = requestedSessionId,
                    generation = activeGeneration
                )
                return Service.START_NOT_STICKY
            }
            StartDisposition.START -> Unit
        }

        stopRequested = false
        ensureChannel(service, spec)
        val block = startBlockReason(
            kind = spec.kind,
            microphoneGranted = NativePermissions.hasMicrophone(service),
            cameraGranted = NativePermissions.hasCamera(service),
            notificationsEnabled = NativePermissions.areNotificationsEnabledForFgs(service, spec.channelId)
        )
        if (block != null) {
            failStart(service, spec, block, requestedSessionId)
            return Service.START_NOT_STICKY
        }

        val startedOk = startAsForeground(service, spec, notificationBuilder(service, requestedSessionId))
        if (!startedOk) {
            failStart(service, spec, REASON_START_FOREGROUND_FAILED, requestedSessionId)
            return Service.START_NOT_STICKY
        }

        val nowElapsed = SystemClock.elapsedRealtime()
        val generation = try {
            SecureStore.get(service.applicationContext).nextAssistanceGeneration()
        } catch (_: Exception) {
            inMemoryGeneration.incrementAndGet()
        }

        synchronized(stateLock) {
            activeService = service
            activeSpec = spec
            activeSessionId = requestedSessionId
            activeKind = spec.kind
            activeGeneration = generation
            startedAtElapsedMs = nowElapsed
            lastCaptureHeartbeatAt = nowElapsed
            receivedFirstCaptureHeartbeat = false
            lastHeartbeatSequence = 0L
            audioTrackLive = false
            videoTrackLive = false
            lastError = null
            leaseTrackerState = requestedSessionId?.let { sid ->
                LeaseTrackerState(
                    sessionGeneration = generation,
                    expectedSessionId = sid,
                    expectedKind = spec.kind,
                    fallbackAnchorElapsedMs = nowElapsed
                )
            }
            isRunning = true
        }

        acquireWakeLock(service, spec)
        startWatchLoops(service, spec, generation)
        NativeEventBus.emitAssistanceStarted(
            sessionId = activeSessionId,
            kind = spec.kind.wireName,
            generation = generation
        )
        return Service.START_NOT_STICKY
    }

    fun handleNotificationStop(
        service: Service,
        spec: ServiceBindingSpec,
        requestedSessionId: String?,
        stopStartId: Int
    ): Int {
        if (stopTargetsOtherSession(activeSessionId, activeKind, requestedSessionId, spec.kind)) {
            return Service.START_NOT_STICKY
        }
        val stoppedSessionId = activeSessionId ?: requestedSessionId
        val stoppedGen = activeGeneration
        stopRequested = true
        clearRuntimeFlags()
        if (!stoppedSessionId.isNullOrEmpty()) {
            try {
                SecureStore.get(service.applicationContext).savePendingChildStop(
                    sessionId = stoppedSessionId,
                    kind = spec.kind.wireName,
                    generation = stoppedGen
                )
            } catch (_: Exception) {
            }
        }
        NativeEventBus.emitAssistanceStopped(
            reason = REASON_CHILD_STOPPED,
            sessionId = stoppedSessionId,
            kind = spec.kind.wireName,
            generation = stoppedGen,
            requiresServerTermination = !stoppedSessionId.isNullOrEmpty()
        )
        shutdown(service, stopStartId = stopStartId)
        return Service.START_NOT_STICKY
    }

    fun handleTaskRemoved(kind: ModalityKind) {
        if (isRunning && activeKind == kind) {
            NativeEventBus.emitAssistanceDetached(
                reason = REASON_TASK_REMOVED_ACTIVE,
                sessionId = activeSessionId,
                kind = kind.wireName,
                generation = activeGeneration
            )
        }
    }

    fun handleSystemTimeout(service: Service, spec: ServiceBindingSpec) {
        if (!isRunning || activeKind != spec.kind) return
        stopWithReason(service, spec, REASON_LEASE_EXPIRED)
    }

    fun handleServiceDestroyed(service: Service, kind: ModalityKind) {
        if (activeService !== service) return
        val destroyedSessionId = activeSessionId
        val destroyedGen = activeGeneration
        stopWatchLoops()
        releaseWakeLock()
        clearRuntimeFlags()
        stopForegroundCompat(service)
        activeService = null
        activeSpec = null
        val deathWasUnrequested = !stopRequested
        stopRequested = false
        if (deathWasUnrequested) {
            NativeEventBus.emitAssistanceStopped(
                reason = REASON_SERVICE_DESTROYED,
                sessionId = destroyedSessionId,
                kind = kind.wireName,
                generation = destroyedGen,
                requiresServerTermination = false
            )
        }
    }

    fun ensureChannel(context: Context, spec: ServiceBindingSpec) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        if (manager.getNotificationChannel(spec.channelId) != null) return
        val channel = NotificationChannel(
            spec.channelId,
            context.getString(spec.channelNameRes),
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = context.getString(spec.channelDescriptionRes)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun startAsForeground(
        service: Service,
        spec: ServiceBindingSpec,
        notification: Notification
    ): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                service.startForeground(spec.notificationId, notification, spec.fgsTypeMask)
            } else {
                service.startForeground(spec.notificationId, notification)
            }
            true
        } catch (_: Throwable) {
            stopForegroundCompat(service)
            false
        }
    }

    private fun failStart(
        service: Service,
        spec: ServiceBindingSpec,
        reason: String,
        requestedSessionId: String?
    ) {
        val gen = activeGeneration
        stopRequested = true
        clearRuntimeFlags()
        lastError = reason
        NativeEventBus.emitAssistanceStartFailed(
            reason = reason,
            kind = spec.kind.wireName,
            sessionId = requestedSessionId,
            generation = gen
        )
        stopWatchLoops()
        releaseWakeLock()
        stopForegroundCompat(service)
        shutdown(service)
    }

    private fun stopWithReason(
        service: Service,
        spec: ServiceBindingSpec,
        reason: String
    ) {
        val sid = activeSessionId
        val gen = activeGeneration
        stopRequested = true
        clearRuntimeFlags()
        if (reason == REASON_PERMISSION_DENIED ||
            reason == REASON_NOTIFICATION_PERMISSION_REQUIRED ||
            reason == REASON_CAPTURE_LOST ||
            reason == REASON_LEASE_EXPIRED
        ) {
            lastError = reason
        }
        NativeEventBus.emitAssistanceStopped(
            reason = reason,
            sessionId = sid,
            kind = spec.kind.wireName,
            generation = gen,
            requiresServerTermination = false
        )
        shutdown(service)
    }

    private fun clearRuntimeFlags() {
        synchronized(stateLock) {
            isRunning = false
            activeSessionId = null
            activeKind = null
            startedAtElapsedMs = 0L
            lastCaptureHeartbeatAt = 0L
            receivedFirstCaptureHeartbeat = false
            lastHeartbeatSequence = 0L
            audioTrackLive = false
            videoTrackLive = false
            leaseTrackerState = null
        }
    }

    private fun shutdown(service: Service, stopStartId: Int? = null) {
        stopWatchLoops()
        releaseWakeLock()
        stopForegroundCompat(service)
        val id = stopStartId ?: lastStartId
        if (id > 0) {
            service.stopSelf(id)
        } else {
            service.stopSelf()
        }
    }

    private fun stopForegroundCompat(service: Service) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                service.stopForeground(Service.STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                service.stopForeground(true)
            }
        } catch (_: Throwable) {
        }
    }

    private fun acquireWakeLock(service: Service, spec: ServiceBindingSpec) {
        try {
            val manager = service.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
            val existing = wakeLock
            if (existing != null) {
                existing.acquire(WAKE_LOCK_TIMEOUT_MS)
                return
            }
            val lock = manager.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, spec.wakeLockTag)
            lock.setReferenceCounted(false)
            lock.acquire(WAKE_LOCK_TIMEOUT_MS)
            wakeLock = lock
        } catch (_: Throwable) {
            wakeLock = null
        }
    }

    private fun renewWakeLock(spec: ServiceBindingSpec?) {
        val lock = wakeLock ?: return
        if (spec == null) return
        try {
            lock.acquire(WAKE_LOCK_TIMEOUT_MS)
        } catch (_: Throwable) {
        }
    }

    private fun releaseWakeLock() {
        val lock = wakeLock ?: return
        wakeLock = null
        try {
            if (lock.isHeld) lock.release()
        } catch (_: Throwable) {
        }
    }

    private fun startWatchLoops(service: Service, spec: ServiceBindingSpec, generation: Long) {
        stopWatchLoops()

        val permRunnable = object : Runnable {
            override fun run() {
                if (!isRunning || activeGeneration != generation) return
                val block = startBlockReason(
                    kind = spec.kind,
                    microphoneGranted = NativePermissions.hasMicrophone(service),
                    cameraGranted = NativePermissions.hasCamera(service),
                    notificationsEnabled = NativePermissions.areNotificationsEnabledForFgs(
                        service,
                        spec.channelId
                    )
                )
                if (block != null) {
                    stopWithReason(service, spec, block)
                    return
                }
                mainHandler.postDelayed(this, PERMISSION_CHECK_INTERVAL_MS)
            }
        }
        activePermissionCheck = permRunnable
        mainHandler.postDelayed(permRunnable, PERMISSION_CHECK_INTERVAL_MS)

        val captureRunnable = object : Runnable {
            override fun run() {
                if (!isRunning || activeGeneration != generation) return
                val decision = captureWatchdogAction(
                    running = true,
                    startedAtElapsed = startedAtElapsedMs,
                    lastHeartbeatAtElapsed = lastCaptureHeartbeatAt,
                    receivedFirstHeartbeat = receivedFirstCaptureHeartbeat,
                    nowElapsed = SystemClock.elapsedRealtime()
                )
                if (decision == WatchdogDecision.STOP) {
                    stopWithReason(service, spec, REASON_CAPTURE_LOST)
                    return
                }
                if (isCaptureHealthy) {
                    renewWakeLock(spec)
                }
                mainHandler.postDelayed(this, CAPTURE_WATCH_INTERVAL_MS)
            }
        }
        activeCaptureCheck = captureRunnable
        mainHandler.postDelayed(captureRunnable, CAPTURE_WATCH_INTERVAL_MS)

        val executor = try {
            Executors.newSingleThreadScheduledExecutor()
        } catch (_: Throwable) {
            return
        }
        sessionWatchdog = executor
        try {
            executor.scheduleWithFixedDelay(
                { runCatching { pollSessionState(service, spec, generation) } },
                SESSION_WATCHDOG_INTERVAL_MS,
                SESSION_WATCHDOG_INTERVAL_MS,
                TimeUnit.MILLISECONDS
            )
        } catch (_: Throwable) {
            stopSessionWatchdog()
        }
    }

    private fun stopWatchLoops() {
        activePermissionCheck?.let { mainHandler.removeCallbacks(it) }
        activePermissionCheck = null
        activeCaptureCheck?.let { mainHandler.removeCallbacks(it) }
        activeCaptureCheck = null
        stopSessionWatchdog()
    }

    private fun stopSessionWatchdog() {
        val executor = sessionWatchdog ?: return
        sessionWatchdog = null
        try {
            executor.shutdownNow()
        } catch (_: Throwable) {
        }
    }

    private fun pollSessionState(service: Service, spec: ServiceBindingSpec, generation: Long) {
        val state = synchronized(stateLock) {
            if (!isRunning || activeGeneration != generation) return
            leaseTrackerState
        } ?: return
        val config = try {
            SecureStore.get(service.applicationContext).config()
        } catch (_: Throwable) {
            null
        } ?: run {
            // Device identity/config absent -> fail closed once offline bound reached.
            if (SystemClock.elapsedRealtime() >= state.monotonicDeadlineElapsedMs) {
                mainHandler.post {
                    if (isRunning && activeGeneration == generation) {
                        stopWithReason(service, spec, REASON_DEVICE_UNAUTHORIZED)
                    }
                }
            }
            return
        }

        val pollStart = SystemClock.elapsedRealtime()
        var httpStatus = -1
        var httpMessage: String? = null
        var serverDate: Long? = null
        var body: JSONObject? = null
        try {
            val response = DeviceHttpClient(config).postDetailed(
                SESSION_STATE_FUNCTION,
                JSONObject().put("session_id", state.expectedSessionId)
            )
            httpStatus = response.statusCode
            serverDate = response.serverDateEpochMs
            body = response.data
        } catch (httpErr: DeviceHttpException) {
            httpStatus = if (httpErr.statusCode > 0) httpErr.statusCode else -1
            httpMessage = httpErr.message
        } catch (_: Throwable) {
            httpStatus = -1
        }
        val pollEnd = SystemClock.elapsedRealtime()

        val result = synchronized(stateLock) {
            evaluateWatchdogPoll(
                state = state,
                currentGeneration = activeGeneration,
                running = isRunning,
                pollStartElapsedMs = pollStart,
                pollEndElapsedMs = pollEnd,
                httpStatus = httpStatus,
                serverDateEpochMs = serverDate,
                body = body,
                httpMessage = httpMessage
            )
        }
        if (result.decision != WatchdogDecision.STOP) return

        mainHandler.post {
            if (!isRunning || activeGeneration != generation) return@post
            if (activeSessionId != state.expectedSessionId || activeKind != state.expectedKind) {
                return@post
            }
            stopWithReason(service, spec, result.stopReason ?: REASON_SESSION_ENDED_BY_PARENT)
        }
    }
}
