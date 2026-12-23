package com.parentcontrol.parent_control

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Visible background sync service.
 *
 * Android limits are real: starting a dataSync foreground service from the
 * background is restricted on Android 12+, Android 15 blocks starting it from
 * BOOT_COMPLETED and caps dataSync runtime. When the system blocks a start the
 * error is stored and surfaced, never hidden.
 */
class GuardianService : Service() {
    companion object {
        private const val CHANNEL_ID = "guardian_status"
        private const val NOTIFICATION_ID = 4101
        private const val TICK_MS = 10_000L
        private const val POLL_INTERVAL_MS = 20_000L
        private const val POLICY_TICK_MS = 60_000L
        internal const val HEARTBEAT_MS = 60_000L
        private const val APPS_UPLOAD_MS = 30 * 60_000L

        internal fun hasValidatedInternet(
            hasInternet: Boolean,
            hasValidated: Boolean
        ): Boolean = hasInternet && hasValidated
        internal const val USAGE_UPLOAD_MS: Long = BuildConfig.USAGE_UPLOAD_INTERVAL_MS
        internal const val INITIAL_RETRY_MS = 30_000L
        internal const val MAX_RETRY_MS = 900_000L
        internal const val JITTER_RATIO = 0.15
        private const val WATCHDOG_INTERVAL_MS = 60_000L
        private const val STALL_FACTOR = 3

        internal data class UsageRetryState(
            val lastSuccessAtMs: Long = 0L,
            val lastAttemptAtMs: Long = 0L,
            val consecutiveFailures: Int = 0,
            val nextRetryEligibleAtMs: Long = 0L,
            val authPaused: Boolean = false
        )

        internal data class CommandUsageOutcome(
            val nextState: UsageRetryState,
            val result: UsageUploadResult?,
            val suppressedByAuthPause: Boolean
        )

        internal enum class UsageUploadErrorCategory {
            PERMISSION_DENIED,
            AUTH_ERROR,
            CLIENT_ERROR,
            SERVER_OR_NETWORK_ERROR
        }

        internal sealed class UsageUploadResult {
            data class Success(val uploadedCount: Int) : UsageUploadResult()
            data class Failure(
                val category: UsageUploadErrorCategory,
                val statusCode: Int = 0
            ) : UsageUploadResult()
        }

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var pendingAcks: Int = 0

        @Volatile
        var lastError: String? = null

        fun start(context: Context): Boolean {
            return try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, GuardianService::class.java)
                )
                true
            } catch (error: Exception) {
                SecureStore.get(context).setLastError(
                    "Android blocked the background service from starting. " +
                        "Open Parent Control and try again."
                )
                false
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, GuardianService::class.java))
        }

        internal fun isUsageUploadDue(
            nowMs: Long,
            lastUploadAtMs: Long,
            intervalMs: Long = USAGE_UPLOAD_MS
        ): Boolean = nowMs - lastUploadAtMs >= intervalMs

        internal fun nextUsageUploadTimestamp(
            uploadedCount: Int,
            nowMs: Long,
            previousLastUploadAtMs: Long
        ): Long = if (uploadedCount > 0) nowMs else previousLastUploadAtMs

        internal fun isUsageUploadEligible(
            state: UsageRetryState,
            nowMs: Long,
            intervalMs: Long = USAGE_UPLOAD_MS
        ): Boolean {
            if (state.authPaused) {
                return false
            }
            if (state.consecutiveFailures > 0 && nowMs < state.nextRetryEligibleAtMs) {
                return false
            }
            if (state.lastSuccessAtMs <= 0L) return true
            if (nowMs <= state.lastSuccessAtMs) return false
            return (nowMs - state.lastSuccessAtMs) >= intervalMs
        }

        internal fun calculateRetryDelayMs(
            consecutiveFailures: Int,
            jitterFactor: Double = 1.0
        ): Long {
            val shift = (consecutiveFailures - 1).coerceIn(0, 30)
            val multiplier = 1L shl shift
            val baseDelay = if (multiplier > MAX_RETRY_MS / INITIAL_RETRY_MS) {
                MAX_RETRY_MS
            } else {
                minOf(INITIAL_RETRY_MS * multiplier, MAX_RETRY_MS)
            }
            val boundedFactor = jitterFactor.coerceIn(1.0 - JITTER_RATIO, 1.0 + JITTER_RATIO)
            val jittered = (baseDelay * boundedFactor).toLong()
            return jittered.coerceIn(INITIAL_RETRY_MS, MAX_RETRY_MS)
        }

        internal fun nextUsageRetryState(
            state: UsageRetryState,
            result: UsageUploadResult,
            nowMs: Long,
            jitterFactor: Double = 1.0
        ): UsageRetryState {
            return when (result) {
                is UsageUploadResult.Success -> UsageRetryState(
                    lastSuccessAtMs = nowMs,
                    lastAttemptAtMs = nowMs,
                    consecutiveFailures = 0,
                    nextRetryEligibleAtMs = 0L,
                    authPaused = false
                )
                is UsageUploadResult.Failure -> {
                    if (result.category == UsageUploadErrorCategory.AUTH_ERROR) {
                        return state.copy(
                            lastAttemptAtMs = nowMs,
                            authPaused = true,
                            nextRetryEligibleAtMs = Long.MAX_VALUE
                        )
                    }
                    val failures = if (state.consecutiveFailures == Int.MAX_VALUE) {
                        Int.MAX_VALUE
                    } else {
                        state.consecutiveFailures + 1
                    }
                    val delay = calculateRetryDelayMs(failures, jitterFactor)
                    val nextEligible = if (nowMs > Long.MAX_VALUE - delay) {
                        Long.MAX_VALUE
                    } else {
                        nowMs + delay
                    }
                    state.copy(
                        lastAttemptAtMs = nowMs,
                        consecutiveFailures = failures,
                        nextRetryEligibleAtMs = nextEligible
                    )
                }
            }
        }

        internal fun resetUsageRetryStateOnConfigChange(): UsageRetryState = UsageRetryState()

        internal fun performUsageUpload(
            hasUsageAccess: Boolean,
            queryRows: () -> List<UsageRow>,
            transport: DeviceUsageTransport,
            onError: (String) -> Unit
        ): UsageUploadResult {
            if (!hasUsageAccess) {
                onError("Usage Access is not granted; usage cannot be uploaded.")
                return UsageUploadResult.Failure(UsageUploadErrorCategory.PERMISSION_DENIED)
            }
            return try {
                val rows = queryRows()
                if (rows.isEmpty()) {
                    return UsageUploadResult.Success(0)
                }
                val accepted = transport.postUsage(rows)
                UsageUploadResult.Success(accepted)
            } catch (error: UsageAccessDeniedException) {
                onError("Usage Access is not granted; usage cannot be uploaded.")
                UsageUploadResult.Failure(UsageUploadErrorCategory.PERMISSION_DENIED)
            } catch (error: DeviceHttpException) {
                onError("Usage upload failed: ${error.message?.take(200) ?: "network error"}")
                val category = when (error.statusCode) {
                    HttpURLConnection.HTTP_UNAUTHORIZED,
                    HttpURLConnection.HTTP_FORBIDDEN -> UsageUploadErrorCategory.AUTH_ERROR
                    in 400..499 -> UsageUploadErrorCategory.CLIENT_ERROR
                    else -> UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR
                }
                UsageUploadResult.Failure(category, error.statusCode)
            } catch (error: Exception) {
                onError("Usage upload failed: ${error.message?.take(200) ?: "network error"}")
                UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR)
            }
        }

        internal data class RequestUsageOutcome(
            val status: String,
            val uploaded: Int?,
            val errorMessage: String?,
            val suppressedByAuthPause: Boolean,
            val nextState: UsageRetryState
        )

        internal data class SyncPolicyOutcome(
            val policyApplied: Boolean,
            val usageEntriesUploaded: Int,
            val suppressedByAuthPause: Boolean,
            val nextState: UsageRetryState
        )

        internal class UsageSyncCoordinator {
            var retryState: UsageRetryState = UsageRetryState()
                private set
            private var configFingerprint: String? = null

            fun checkAndResetOnConfigChange(config: SyncConfig): Boolean {
                val fingerprint =
                    "${config.deviceId}|${config.familyId}|${SecureStore.sha256Hex(config.deviceSecret)}"
                if (fingerprint == configFingerprint) return false
                configFingerprint = fingerprint
                retryState = resetUsageRetryStateOnConfigChange()
                return true
            }

            fun runScheduledTick(
                config: SyncConfig,
                nowMs: Long,
                intervalMs: Long = USAGE_UPLOAD_MS,
                jitterFactor: Double = 1.0,
                hasUsageAccess: Boolean,
                queryRows: () -> List<UsageRow>,
                transportFactory: (SyncConfig) -> DeviceUsageTransport,
                onError: (String) -> Unit
            ): UsageRetryState {
                checkAndResetOnConfigChange(config)
                val transport = transportFactory(config)
                retryState = executeScheduledUsageUpload(
                    retryState,
                    nowMs,
                    intervalMs,
                    jitterFactor
                ) {
                    performUsageUpload(hasUsageAccess, queryRows, transport, onError)
                }
                return retryState
            }

            fun runRequestUsage(
                nowMs: Long,
                jitterFactor: Double = 1.0,
                hasUsageAccess: Boolean,
                queryRows: () -> List<UsageRow>,
                transport: DeviceUsageTransport,
                onError: (String) -> Unit
            ): RequestUsageOutcome {
                val outcome = executeCommandUsageUpload(retryState, nowMs, jitterFactor) {
                    performUsageUpload(hasUsageAccess, queryRows, transport, onError)
                }
                retryState = outcome.nextState
                if (outcome.suppressedByAuthPause) {
                    return RequestUsageOutcome(
                        status = "failed",
                        uploaded = null,
                        errorMessage = "Device authentication is paused until configuration is updated.",
                        suppressedByAuthPause = true,
                        nextState = retryState
                    )
                }
                return when (val usageResult = outcome.result) {
                    is UsageUploadResult.Success -> RequestUsageOutcome(
                        status = "succeeded",
                        uploaded = usageResult.uploadedCount,
                        errorMessage = null,
                        suppressedByAuthPause = false,
                        nextState = retryState
                    )
                    is UsageUploadResult.Failure -> RequestUsageOutcome(
                        status = "failed",
                        uploaded = null,
                        errorMessage = if (usageResult.category == UsageUploadErrorCategory.PERMISSION_DENIED) {
                            "No usage data could be uploaded. Check Usage Access on the device."
                        } else {
                            "Usage upload failed."
                        },
                        suppressedByAuthPause = false,
                        nextState = retryState
                    )
                    null -> RequestUsageOutcome(
                        status = "failed",
                        uploaded = null,
                        errorMessage = "Usage upload failed.",
                        suppressedByAuthPause = false,
                        nextState = retryState
                    )
                }
            }

            fun runSyncPolicy(
                nowMs: Long,
                jitterFactor: Double = 1.0,
                applyPolicy: () -> Boolean,
                hasUsageAccess: Boolean,
                queryRows: () -> List<UsageRow>,
                transport: DeviceUsageTransport,
                onError: (String) -> Unit
            ): SyncPolicyOutcome {
                val policyApplied = applyPolicy()
                val outcome = executeCommandUsageUpload(retryState, nowMs, jitterFactor) {
                    performUsageUpload(hasUsageAccess, queryRows, transport, onError)
                }
                retryState = outcome.nextState
                val uploaded = (outcome.result as? UsageUploadResult.Success)?.uploadedCount ?: 0
                return SyncPolicyOutcome(
                    policyApplied = policyApplied,
                    usageEntriesUploaded = uploaded,
                    suppressedByAuthPause = outcome.suppressedByAuthPause,
                    nextState = retryState
                )
            }
        }

        internal fun executeScheduledUsageUpload(
            state: UsageRetryState,
            nowMs: Long,
            intervalMs: Long = USAGE_UPLOAD_MS,
            jitterFactor: Double = 1.0,
            uploader: () -> UsageUploadResult
        ): UsageRetryState {
            if (!isUsageUploadEligible(state, nowMs, intervalMs)) {
                return state
            }
            return nextUsageRetryState(state, uploader(), nowMs, jitterFactor)
        }

        internal fun executeCommandUsageUpload(
            state: UsageRetryState,
            nowMs: Long,
            jitterFactor: Double = 1.0,
            uploader: () -> UsageUploadResult
        ): CommandUsageOutcome {
            if (state.authPaused) {
                return CommandUsageOutcome(
                    nextState = state,
                    result = null,
                    suppressedByAuthPause = true
                )
            }
            val uploadResult = uploader()
            val nextState = nextUsageRetryState(state, uploadResult, nowMs, jitterFactor)
            return CommandUsageOutcome(
                nextState = nextState,
                result = uploadResult,
                suppressedByAuthPause = false
            )
        }

        internal fun randomJitterFactor(): Double =
            (1.0 - JITTER_RATIO) + Math.random() * (2.0 * JITTER_RATIO)
    }

    private data class BatteryState(val level: Int?, val charging: Boolean)

    private lateinit var store: SecureStore
    private lateinit var applier: PolicyApplier
    private lateinit var executor: ScheduledExecutorService
    private lateinit var watchdogExecutor: ScheduledExecutorService
    private var tickFuture: ScheduledFuture<*>? = null
    private var nextPollAllowedAt = 0L
    private var pollBackoffMs = POLL_INTERVAL_MS
    private var lastHeartbeatAt = 0L
    private var lastAppsUploadAt = 0L
    private val usageCoordinator = UsageSyncCoordinator()
    private var lastPolicyTickAt = 0L
    private var lastLocationUploadMillis = 0L
    private var lastMockWarningMillis = 0L

    /** Last moment a scheduler tick started or finished, read by the watchdog. */
    @Volatile
    private var lastTickAt = 0L

    @Volatile
    private var watchdogRunning = false

    private var stallRecoveries = 0

    /**
     * One tick, isolated so a failure can never kill the scheduled loop.
     *
     * `scheduleWithFixedDelay` cancels all future runs when the task throws;
     * an exception from error reporting used to freeze presence while the
     * foreground notification still claimed the service was running.
     */
    private val tickTask = Runnable {
        runCatching { tick() }.onFailure { error ->
            runCatching {
                recordError(error.message ?: "Background sync stopped unexpectedly.")
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        store = try {
            SecureStore.get(applicationContext)
        } catch (error: Exception) {
            lastError = "Encrypted storage could not be opened."
            stopSelf()
            return
        }
        applier = PolicyApplier(applicationContext, store)
        isRunning = true
        NativeEventBus.emitServiceStatus(true, store.lastError())
        createChannel()
        try {
            startAsForeground(getString(R.string.guardian_notification_text))
        } catch (error: Exception) {
            recordError("The background service notification could not be shown.")
            stopSelf()
            return
        }
        if (!store.hasConfig()) {
            recordError("Background sync is not configured on this device.")
            stopSelf()
            return
        }
        if (!NativePermissions.hasNotifications(this)) {
            recordError("Notification permission is required for visible background sync.")
            stopSelf()
            return
        }
        executor = Executors.newSingleThreadScheduledExecutor()
        watchdogExecutor = Executors.newSingleThreadScheduledExecutor()
        lastTickAt = System.currentTimeMillis()
        tickFuture = executor.scheduleWithFixedDelay(
            tickTask,
            0L,
            TICK_MS,
            TimeUnit.MILLISECONDS
        )
        startWatchdog()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!::store.isInitialized || !store.hasConfig()) {
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Keep GuardianService alive across task removal; OEMs may still freeze
        // the UID unless the user excludes the app from battery optimization.
        NativeEventBus.emit(
            mapOf(
                "type" to "guardian_task_removed",
                "running" to isRunning
            )
        )
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        isRunning = false
        pendingAcks = 0
        watchdogRunning = false
        tickFuture?.cancel(false)
        tickFuture = null
        if (::executor.isInitialized) {
            executor.shutdownNow()
        }
        if (::watchdogExecutor.isInitialized) {
            watchdogExecutor.shutdownNow()
        }
        val error = if (::store.isInitialized) store.lastError() else lastError
        NativeEventBus.emitServiceStatus(false, error)
        super.onDestroy()
        stopForegroundCompat()
    }

    /**
     * Android 15+ enforces time limits on dataSync foreground services. The
     * system requires a prompt stop; the limitation is surfaced, not hidden.
     */
    override fun onTimeout(startId: Int) {
        handleServiceTimeout()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        handleServiceTimeout()
    }

    private fun handleServiceTimeout() {
        recordError(
            "Android stopped background sync because its time limit was reached. " +
                "Open Parent Control to resume it."
        )
        stopSelf()
    }

    private fun tick() {
        if (!isRunning) return
        lastTickAt = System.currentTimeMillis()
        try {
            runTick()
        } finally {
            // Recording progress at the end keeps a slow but healthy tick from
            // looking stalled to the watchdog.
            lastTickAt = System.currentTimeMillis()
        }
    }

    private fun runTick() {
        if (!isRunning) return
        if (!store.shouldRunGuardian()) {
            stopSelf()
            return
        }
        val config = store.config()
        if (config == null) {
            recordError("Background sync is not configured on this device.")
            stopSelf()
            return
        }
        if (configChanged(config)) {
            // Pairing or credential recovery rewrote the sync config while this
            // service kept running. Resume at once with the new credential
            // instead of waiting out the old poll backoff or heartbeat timer.
            nextPollAllowedAt = 0L
            pollBackoffMs = POLL_INTERVAL_MS
            lastPolicyTickAt = 0L
            lastHeartbeatAt = 0L
            lastAppsUploadAt = 0L
        }
        val client = DeviceHttpClient(config)
        val now = System.currentTimeMillis()

        if (now - lastPolicyTickAt >= POLICY_TICK_MS) {
            lastPolicyTickAt = now
            val result = applier.tick()
            if (result != null) {
                val errors = result.optJSONArray("errors")
                if (errors != null && errors.length() > 0) {
                    recordError(errorSummary(errors))
                }
            }
        }

        if (now >= nextPollAllowedAt) {
            try {
                pollCommands(client)
                pollBackoffMs = POLL_INTERVAL_MS
                nextPollAllowedAt = now + POLL_INTERVAL_MS
            } catch (error: Exception) {
                val status = (error as? DeviceHttpException)?.statusCode ?: 0
                val multiplier = when {
                    status == HttpURLConnection.HTTP_UNAUTHORIZED -> 6
                    status == HttpURLConnection.HTTP_FORBIDDEN -> 6
                    status == 429 -> 3
                    else -> 2
                }
                pollBackoffMs = (pollBackoffMs * multiplier).coerceAtMost(300_000L)
                nextPollAllowedAt = now + pollBackoffMs
                recordError("Background sync failed: ${error.message?.take(200) ?: "network error"}")
            }
        }

        if (now - lastHeartbeatAt >= HEARTBEAT_MS) {
            lastHeartbeatAt = if (sendHeartbeat(client)) now else now - HEARTBEAT_MS + 60_000L
        }
        if (now - lastAppsUploadAt >= APPS_UPLOAD_MS) {
            if (uploadApps(client)) lastAppsUploadAt = now
        }
        usageCoordinator.runScheduledTick(
            config = config,
            nowMs = now,
            intervalMs = USAGE_UPLOAD_MS,
            jitterFactor = randomJitterFactor(),
            hasUsageAccess = UsageReporter.hasAccess(this),
            queryRows = {
                val start = TimeUtils.addDays(TimeUtils.startOfLocalDay(now), -1)
                UsageReporter.query(this, start, now).take(500)
            },
            transportFactory = { cfg -> if (cfg === config) client else DeviceHttpClient(cfg) },
            onError = { message -> recordError(message) }
        )
        uploadPendingLocation(client)
    }

    private fun configChanged(config: SyncConfig): Boolean =
        usageCoordinator.checkAndResetOnConfigChange(config)

    /**
     * Watches the scheduler, not the network: the scheduled tick is what keeps
     * presence fresh. When it stops running (a task that died, a blocked
     * thread) the foreground notification still claims the service works, so
     * the stall is recorded, the tick loop is re-armed and an event is emitted
     * for the UI. No new permission or wakelock is involved.
     */
    private fun startWatchdog() {
        if (watchdogRunning) return
        watchdogRunning = true
        watchdogExecutor.scheduleWithFixedDelay(
            {
                runCatching { watchdogCheck() }.onFailure {
                    runCatching { recordError("Background sync watchdog failed.") }
                }
            },
            WATCHDOG_INTERVAL_MS,
            WATCHDOG_INTERVAL_MS,
            TimeUnit.MILLISECONDS
        )
    }

    private fun watchdogCheck() {
        if (!isRunning) return
        val now = System.currentTimeMillis()
        val last = lastTickAt
        if (last <= 0L) {
            lastTickAt = now
            return
        }
        val stalledMs = now - last
        if (stalledMs <= STALL_FACTOR * TICK_MS) return
        recoverFromStall(stalledMs)
    }

    private fun recoverFromStall(stalledMs: Long) {
        if (!isRunning) return
        if (!::executor.isInitialized || executor.isShutdown) return
        tickFuture?.cancel(false)
        lastTickAt = System.currentTimeMillis()
        stallRecoveries += 1
        tickFuture = executor.scheduleWithFixedDelay(
            tickTask,
            0L,
            TICK_MS,
            TimeUnit.MILLISECONDS
        )
        runCatching {
            recordError(
                "Background sync stalled for ${stalledMs / 1000} s; it was restarted automatically."
            )
        }
        NativeEventBus.emit(
            mapOf(
                "type" to "guardian_stall_recovered",
                "stalledMs" to stalledMs,
                "recoveryCount" to stallRecoveries
            )
        )
    }

    private fun pollCommands(client: DeviceHttpClient) {
        val data = client.post(
            "device-command",
            JSONObject().put("action", "poll")
        )
        store.setLastPollAt(System.currentTimeMillis())
        clearError()
        val commands = data.optJSONArray("commands") ?: JSONArray()
        for (index in 0 until commands.length()) {
            val command = commands.optJSONObject(index) ?: continue
            handleCommand(client, command)
        }
    }

    private fun handleCommand(client: DeviceHttpClient, command: JSONObject) {
        val commandId = command.optString("id", "").trim()
        if (commandId.isEmpty()) return
        if (store.handledCommands().contains(commandId)) return
        val commandType = command.optString("type", "")
        val expiresAt = TimeUtils.parseIso(command.optString("expires_at"))
        if (expiresAt != null && expiresAt < System.currentTimeMillis()) {
            pendingAcks += 1
            try {
                sendAck(client, commandId, "expired", JSONObject())
                store.markCommandHandled(commandId)
            } catch (error: Exception) {
                recordError("An expired command could not be acknowledged: ${error.message}")
            } finally {
                pendingAcks -= 1
            }
            NativeEventBus.emitCommand(commandId, commandType, "expired")
            return
        }

        val payload = command.optJSONObject("payload") ?: JSONObject()
        var status = "failed"
        var result = JSONObject()
        var errorMessage: String? = null
        pendingAcks += 1
        try {
            when (commandType) {
                "apply_policy" -> {
                    val policy = payload.optJSONObject("policy")
                    if (policy == null) {
                        errorMessage = "The apply_policy command did not include a policy."
                    } else {
                        val version = payload.optInt("version", store.appliedVersion())
                        result = applier.apply(policy, version)
                        val success = result.optBoolean("success", false)
                        status = if (success) "succeeded" else "failed"
                        if (!success) errorMessage = errorSummary(result.optJSONArray("errors"))
                        if (success) {
                            uploadApps(client)
                            lastAppsUploadAt = System.currentTimeMillis()
                        }
                    }
                }
                "sync_policy" -> {
                    result = applier.applyStoredPolicy()
                    val success = result.optBoolean("success", false)
                    status = if (success) "succeeded" else "failed"
                    if (!success) errorMessage = errorSummary(result.optJSONArray("errors"))
                    val appsUploaded = uploadApps(client)
                    if (appsUploaded) {
                        lastAppsUploadAt = System.currentTimeMillis()
                    }
                    val syncOutcome = usageCoordinator.runSyncPolicy(
                        nowMs = System.currentTimeMillis(),
                        jitterFactor = randomJitterFactor(),
                        applyPolicy = { success },
                        hasUsageAccess = UsageReporter.hasAccess(this),
                        queryRows = {
                            val now = System.currentTimeMillis()
                            val start = TimeUtils.addDays(TimeUtils.startOfLocalDay(now), -1)
                            UsageReporter.query(this, start, now).take(500)
                        },
                        transport = client,
                        onError = { message -> recordError(message) }
                    )
                    result.put("apps_uploaded", appsUploaded)
                    result.put("usage_entries_uploaded", syncOutcome.usageEntriesUploaded)
                }
                "request_usage" -> {
                    val reqOutcome = usageCoordinator.runRequestUsage(
                        nowMs = System.currentTimeMillis(),
                        jitterFactor = randomJitterFactor(),
                        hasUsageAccess = UsageReporter.hasAccess(this),
                        queryRows = {
                            val now = System.currentTimeMillis()
                            val start = TimeUtils.addDays(TimeUtils.startOfLocalDay(now), -1)
                            UsageReporter.query(this, start, now).take(500)
                        },
                        transport = client,
                        onError = { message -> recordError(message) }
                    )
                    status = reqOutcome.status
                    if (reqOutcome.uploaded != null) {
                        result = JSONObject().put("uploaded", reqOutcome.uploaded)
                    }
                    if (reqOutcome.errorMessage != null) {
                        errorMessage = reqOutcome.errorMessage
                    }
                }
                "request_location" -> {
                    val fix = LiveState.lastFix
                    if (!LiveState.tracking || fix == null) {
                        errorMessage = "Location sharing is not active on this device."
                    } else {
                        val uploaded = uploadLocation(client, fix)
                        if (uploaded) {
                            status = "succeeded"
                            result = JSONObject().put("uploaded", true)
                        } else {
                            errorMessage = "The location fix could not be uploaded."
                        }
                    }
                }
                "end_session" -> {
                    NativeEventBus.emitCommand(commandId, commandType, "failed")
                    errorMessage = "Session media is managed by the visible assistance screen and " +
                        "cannot be ended by the background service."
                }
                else -> {
                    errorMessage = "Unsupported command type: ${commandType.ifBlank { "unknown" }}."
                }
            }
        } catch (error: Exception) {
            errorMessage = error.message?.take(300) ?: "The command could not be executed."
        } finally {
            pendingAcks -= 1
        }

        if (errorMessage != null) {
            result.put("errors", JSONArray().put(errorMessage))
            recordError(errorMessage)
        }
        try {
            sendAck(client, commandId, status, result)
            store.markCommandHandled(commandId)
        } catch (error: Exception) {
            recordError("The command result could not be delivered to the server: ${error.message}")
        }
        NativeEventBus.emitCommand(commandId, commandType, status)
    }

    /** The ack schema is exactly {action, command_id, status, result}. */
    private fun sendAck(
        client: DeviceHttpClient,
        commandId: String,
        status: String,
        result: JSONObject
    ) {
        val body = JSONObject()
            .put("action", "ack")
            .put("command_id", commandId)
            .put("status", status)
            .put("result", result)
        client.post("device-command", body)
    }

    private fun sendHeartbeat(client: DeviceHttpClient): Boolean {
        return try {
            val battery = batteryStatus()
            val capabilities = JSONObject()
                .put("enforcement_mode", enforcementMode())
                .put("usage_access_granted", NativePermissions.hasUsageAccess(this))
                .put("location_granted", NativePermissions.hasFineLocation(this))
                .put("background_location_granted", NativePermissions.hasBackgroundLocation(this))
                .put("camera_granted", NativePermissions.hasCamera(this))
                .put("microphone_granted", NativePermissions.hasMicrophone(this))
                .put("notifications_granted", NativePermissions.hasNotifications(this))
            val body = JSONObject()
                .put("action", "heartbeat")
                .put("is_charging", battery.charging)
                .put("online", isOnline())
                .put("capabilities", capabilities)
            // No invented value: the field is omitted when the device does not
            // report a battery percentage.
            battery.level?.let { body.put("battery_level", it) }
            val data = client.post("device-telemetry", body)
            val pending = data.optInt("pending_policy_version", 0)
            if (pending > store.appliedVersion()) {
                nextPollAllowedAt = 0L
            }
            true
        } catch (error: Exception) {
            recordError("Heartbeat failed: ${error.message?.take(200) ?: "network error"}")
            false
        }
    }

    private fun uploadApps(client: DeviceHttpClient): Boolean {
        return try {
            val installed = InstalledAppsProvider.load(this).take(500)
            if (installed.isEmpty()) return false
            val owner = applier.isDeviceOwner()
            val apps = JSONArray()
            for (app in installed) {
                val entry = JSONObject()
                    .put("package_name", app.packageName)
                    .put("label", app.label)
                    .put("is_system", app.isSystem)
                    // Without Device Owner the OS gives us no authoritative value;
                    // false is reported rather than claiming that an app is blocked.
                    .put("is_suspended", owner && applier.isSuspended(app.packageName))
                    .put("version_name", app.versionName ?: "")
                apps.put(entry)
            }
            client.post(
                "device-telemetry",
                JSONObject().put("action", "apps_upload").put("apps", apps)
            )
            true
        } catch (error: Exception) {
            recordError("App list upload failed: ${error.message?.take(200) ?: "network error"}")
            false
        }
    }

    private fun uploadUsageWithResult(client: DeviceUsageTransport): UsageUploadResult =
        performUsageUpload(
            hasUsageAccess = UsageReporter.hasAccess(this),
            queryRows = {
                val now = System.currentTimeMillis()
                val start = TimeUtils.addDays(TimeUtils.startOfLocalDay(now), -1)
                UsageReporter.query(this, start, now).take(500)
            },
            transport = client,
            onError = { message -> recordError(message) }
        )

    private fun uploadPendingLocation(client: DeviceHttpClient) {
        if (!LiveState.tracking) return
        val fix = LiveState.lastFix ?: return
        if (fix.timestampMillis <= lastLocationUploadMillis) return
        if (fix.isMock) {
            val now = System.currentTimeMillis()
            if (now - lastMockWarningMillis > 5 * 60_000L) {
                lastMockWarningMillis = now
                recordError("A mock location provider is active; the location was not uploaded.")
            }
            lastLocationUploadMillis = fix.timestampMillis
            return
        }
        if (uploadLocation(client, fix)) {
            lastLocationUploadMillis = fix.timestampMillis
        }
    }

    private fun uploadLocation(client: DeviceHttpClient, fix: LiveFix): Boolean {
        return try {
            val body = JSONObject()
                .put("action", "location_upload")
                .put("lat", fix.lat)
                .put("lng", fix.lng)
                .put("accuracy_m", fix.accuracyM)
                .put("recorded_at", TimeUtils.isoFromMillis(fix.timestampMillis))
                .put("source", fix.source)
            client.post("device-telemetry", body)
            true
        } catch (error: Exception) {
            recordError("Location upload failed: ${error.message?.take(200) ?: "network error"}")
            false
        }
    }

    private fun batteryStatus(): BatteryState {
        val manager = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
        val propertyLevel = try {
            manager?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        } catch (_: Exception) {
            null
        }
        val sticky = registerReceiver(
            null,
            android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        )
        val status = sticky?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
        val level = when {
            propertyLevel != null && propertyLevel in 0..100 -> propertyLevel
            sticky != null -> {
                val raw = sticky.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                val scale = sticky.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
                if (raw in 0..1000 && scale > 0) {
                    ((raw.toDouble() / scale.toDouble()) * 100.0).toInt().coerceIn(0, 100)
                } else {
                    null
                }
            }
            else -> null
        }
        return BatteryState(level, charging)
    }

    private fun isOnline(): Boolean {
        return try {
            val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val network = manager.activeNetwork ?: return false
            val capabilities = manager.getNetworkCapabilities(network) ?: return false
            hasValidatedInternet(
                hasInternet = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET),
                hasValidated = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            )
        } catch (_: Exception) {
            false
        }
    }

    /** Delegates to [EnforcementMode], the single source of truth shared with the policy ack. */
    private fun enforcementMode(): String =
        EnforcementMode.of(applier.isDeviceOwner(), applier.isAdminActive())

    private fun errorSummary(errors: JSONArray?): String {
        if (errors == null || errors.length() == 0) return "The policy could not be applied."
        val values = ArrayList<String>()
        for (index in 0 until errors.length()) {
            val value = errors.optString(index, "").trim()
            if (value.isNotEmpty()) values.add(value)
        }
        return values.joinToString(" ").take(300)
    }

    private fun recordError(message: String) {
        val safe = message.take(300)
        if (store.lastError() == safe) return
        store.setLastError(safe)
        lastError = safe
        NativeEventBus.emitServiceStatus(isRunning, safe)
        updateNotification(getString(R.string.guardian_notification_error_text))
    }

    private fun clearError() {
        if (store.lastError() == null && lastError == null) return
        store.setLastError(null)
        lastError = null
        NativeEventBus.emitServiceStatus(isRunning, null)
        updateNotification(getString(R.string.guardian_notification_text))
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val existing = manager.getNotificationChannel(CHANNEL_ID)
        if (existing != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.guardian_channel_name),
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = getString(R.string.guardian_channel_description)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(text: String): Notification {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(getString(R.string.guardian_notification_title))
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_stat_guardian)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }

    private fun startAsForeground(text: String) {
        val notification = buildNotification(text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun updateNotification(text: String) {
        // Updating the existing notification keeps the foreground service visible.
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification(text))
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }
}
