package com.parentcontrol.parent_control

import com.parentcontrol.parent_control.GuardianService.Companion.INITIAL_RETRY_MS
import com.parentcontrol.parent_control.GuardianService.Companion.MAX_RETRY_MS
import com.parentcontrol.parent_control.GuardianService.Companion.UsageSyncCoordinator
import com.parentcontrol.parent_control.GuardianService.Companion.UsageUploadErrorCategory
import com.parentcontrol.parent_control.GuardianService.Companion.UsageUploadResult
import com.parentcontrol.parent_control.GuardianService.Companion.performUsageUpload
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class UsageUploadFakeTransportTest {

    companion object {
        private const val DEBUG_INTERVAL_MS = 120_000L
        private const val RELEASE_INTERVAL_MS = 3_600_000L
        private const val TICK_MS = 10_000L
        private const val T0 = 1_700_000_000_000L

        private fun sampleRows(count: Int = 2): List<UsageRow> =
            (1..count).map { index ->
                UsageRow(
                    day = "2026-12-11",
                    packageName = "com.example.app$index",
                    label = "App $index",
                    totalMs = index * 30_000L,
                    lastUsedAtMillis = T0
                )
            }

        private fun testConfig(suffix: String = "a"): SyncConfig = SyncConfig(
            supabaseUrl = "https://example.invalid",
            publishableKey = "test-pub-key-$suffix",
            deviceId = "test-device-$suffix",
            deviceSecret = "test-secret-$suffix",
            familyId = "test-family-$suffix"
        )
    }

    private class FakeDeviceUsageTransport : DeviceUsageTransport {
        var nextAction: (List<UsageRow>) -> Int = { rows -> rows.size }
        var invocations: Int = 0
            private set
        var lastRowCount: Int = -1
            private set

        override fun postUsage(rows: List<UsageRow>): Int {
            invocations += 1
            lastRowCount = rows.size
            return nextAction(rows)
        }
    }

    @Test
    fun httpClassification_mapsAllStatusCodesAndExceptionsThroughProductionPath() {
        val transport = FakeDeviceUsageTransport()

        // HTTP 200 with rows
        transport.nextAction = { rows -> rows.size }
        val okRows = performUsageUpload(true, { sampleRows(3) }, transport) {}
        assertEquals(UsageUploadResult.Success(3), okRows)

        // Zero rows (no HTTP POST needed, Success(0))
        val okZero = performUsageUpload(true, { emptyList() }, transport) {}
        assertEquals(UsageUploadResult.Success(0), okZero)

        // HTTP 401 -> AUTH_ERROR(401)
        transport.nextAction = { throw DeviceHttpException("Unauthorized", 401) }
        val fail401 = performUsageUpload(true, { sampleRows(1) }, transport) {}
        assertEquals(
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, 401),
            fail401
        )

        // HTTP 403 -> AUTH_ERROR(403)
        transport.nextAction = { throw DeviceHttpException("Forbidden", 403) }
        val fail403 = performUsageUpload(true, { sampleRows(1) }, transport) {}
        assertEquals(
            UsageUploadResult.Failure(UsageUploadErrorCategory.AUTH_ERROR, 403),
            fail403
        )

        // Other HTTP 4xx -> CLIENT_ERROR(400)
        transport.nextAction = { throw DeviceHttpException("Bad Request", 400) }
        val fail400 = performUsageUpload(true, { sampleRows(1) }, transport) {}
        assertEquals(
            UsageUploadResult.Failure(UsageUploadErrorCategory.CLIENT_ERROR, 400),
            fail400
        )

        // HTTP 5xx -> SERVER_OR_NETWORK_ERROR(503)
        transport.nextAction = { throw DeviceHttpException("Service Unavailable", 503) }
        val fail503 = performUsageUpload(true, { sampleRows(1) }, transport) {}
        assertEquals(
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR, 503),
            fail503
        )

        // Timeout / network exception -> SERVER_OR_NETWORK_ERROR(0)
        transport.nextAction = { throw SocketTimeoutException("read timed out") }
        val failTimeout = performUsageUpload(true, { sampleRows(1) }, transport) {}
        assertEquals(
            UsageUploadResult.Failure(UsageUploadErrorCategory.SERVER_OR_NETWORK_ERROR, 0),
            failTimeout
        )
    }

    @Test
    fun scenarioA_http401Suppression_blocksSubsequentScheduledTicks() {
        val coordinator = UsageSyncCoordinator()
        val transport = FakeDeviceUsageTransport().apply {
            nextAction = { throw DeviceHttpException("Unauthorized", 401) }
        }
        val cfg = testConfig("401")

        val state1 = coordinator.runScheduledTick(
            config = cfg,
            nowMs = T0,
            intervalMs = RELEASE_INTERVAL_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows() },
            transportFactory = { transport },
            onError = {}
        )
        assertTrue(state1.authPaused)
        assertEquals(1, transport.invocations)

        val state2 = coordinator.runScheduledTick(
            config = cfg,
            nowMs = T0 + TICK_MS,
            intervalMs = RELEASE_INTERVAL_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows() },
            transportFactory = { transport },
            onError = {}
        )
        assertTrue(state2.authPaused)
        assertEquals(1, transport.invocations)
    }

    @Test
    fun scenarioBAndC_http403Suppression_blocksTicksBeyond15MinAnd60Min() {
        val coordinator = UsageSyncCoordinator()
        val transport = FakeDeviceUsageTransport().apply {
            nextAction = { throw DeviceHttpException("Forbidden", 403) }
        }
        val cfg = testConfig("403")

        coordinator.runScheduledTick(
            config = cfg,
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows() },
            transportFactory = { transport },
            onError = {}
        )
        assertEquals(1, transport.invocations)
        assertTrue(coordinator.retryState.authPaused)

        val probes = listOf(
            T0 + TICK_MS,
            T0 + INITIAL_RETRY_MS,
            T0 + DEBUG_INTERVAL_MS,
            T0 + MAX_RETRY_MS + 1_000L,
            T0 + RELEASE_INTERVAL_MS + 60_000L
        )
        for (now in probes) {
            coordinator.runScheduledTick(
                config = cfg,
                nowMs = now,
                intervalMs = RELEASE_INTERVAL_MS,
                hasUsageAccess = true,
                queryRows = { sampleRows() },
                transportFactory = { transport },
                onError = {}
            )
        }
        assertEquals(1, transport.invocations)
        assertTrue(coordinator.retryState.authPaused)
    }

    @Test
    fun scenarioDAndE_requestUsageAndSyncPolicy_doNotBypassAuthPause() {
        val coordinator = UsageSyncCoordinator()
        val transport = FakeDeviceUsageTransport().apply {
            nextAction = { throw DeviceHttpException("Unauthorized", 401) }
        }
        val cfg = testConfig("cmd")

        coordinator.runScheduledTick(
            config = cfg,
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows() },
            transportFactory = { transport },
            onError = {}
        )
        assertEquals(1, transport.invocations)

        // Scenario D: request_usage suppressed
        val reqOutcome = coordinator.runRequestUsage(
            nowMs = T0 + TICK_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows() },
            transport = transport,
            onError = {}
        )
        assertTrue(reqOutcome.suppressedByAuthPause)
        assertEquals("failed", reqOutcome.status)
        assertNull(reqOutcome.uploaded)
        assertEquals("Device authentication is paused until configuration is updated.", reqOutcome.errorMessage)
        assertEquals(1, transport.invocations)

        // Scenario E: sync_policy applies policy but suppresses telemetry upload
        val syncOutcome = coordinator.runSyncPolicy(
            nowMs = T0 + 2 * TICK_MS,
            applyPolicy = { true },
            hasUsageAccess = true,
            queryRows = { sampleRows() },
            transport = transport,
            onError = {}
        )
        assertTrue(syncOutcome.policyApplied)
        assertTrue(syncOutcome.suppressedByAuthPause)
        assertEquals(0, syncOutcome.usageEntriesUploaded)
        assertEquals(1, transport.invocations)
        assertTrue(coordinator.retryState.authPaused)
    }

    @Test
    fun scenarioFAndG_configChangeRecoveryAndRePause_respectsFingerprintEquality() {
        val coordinator = UsageSyncCoordinator()
        val transport = FakeDeviceUsageTransport().apply {
            nextAction = { throw DeviceHttpException("Unauthorized", 401) }
        }
        val cfg1 = testConfig("v1")
        val cfg1Copy = testConfig("v1")
        val cfg2 = testConfig("v2")

        coordinator.runScheduledTick(
            config = cfg1,
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows() },
            transportFactory = { transport },
            onError = {}
        )
        assertTrue(coordinator.retryState.authPaused)
        assertEquals(1, transport.invocations)

        // Equivalent configuration must NOT clear pause
        coordinator.runScheduledTick(
            config = cfg1Copy,
            nowMs = T0 + DEBUG_INTERVAL_MS,
            intervalMs = DEBUG_INTERVAL_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows() },
            transportFactory = { transport },
            onError = {}
        )
        assertTrue(coordinator.retryState.authPaused)
        assertEquals(1, transport.invocations)

        // Genuine config change clears pause and allows HTTP 200 recovery
        transport.nextAction = { rows -> rows.size }
        val recovered = coordinator.runScheduledTick(
            config = cfg2,
            nowMs = T0 + DEBUG_INTERVAL_MS + TICK_MS,
            intervalMs = DEBUG_INTERVAL_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows(4) },
            transportFactory = { transport },
            onError = {}
        )
        assertFalse(recovered.authPaused)
        assertEquals(0, recovered.consecutiveFailures)
        assertEquals(2, transport.invocations)

        // Scenario G: HTTP 403 reappears on next eligible interval -> re-pauses
        transport.nextAction = { throw DeviceHttpException("Forbidden", 403) }
        val rePaused = coordinator.runScheduledTick(
            config = cfg2,
            nowMs = T0 + 2 * DEBUG_INTERVAL_MS + TICK_MS,
            intervalMs = DEBUG_INTERVAL_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows(2) },
            transportFactory = { transport },
            onError = {}
        )
        assertTrue(rePaused.authPaused)
        assertEquals(3, transport.invocations)

        val reqBlocked = coordinator.runRequestUsage(
            nowMs = T0 + 2 * DEBUG_INTERVAL_MS + 2 * TICK_MS,
            hasUsageAccess = true,
            queryRows = { sampleRows(2) },
            transport = transport,
            onError = {}
        )
        assertTrue(reqBlocked.suppressedByAuthPause)
        assertEquals(3, transport.invocations)
    }

    @Test
    fun scenarioHAndI_transientBackoffAndZeroRowSuccess_behaveDeterministically() {
        val coordinator = UsageSyncCoordinator()
        val transport = FakeDeviceUsageTransport().apply {
            nextAction = { throw IOException("network unreachable") }
        }
        val cfg = testConfig("transient")

        val fail1 = coordinator.runScheduledTick(
            config = cfg,
            nowMs = T0,
            intervalMs = DEBUG_INTERVAL_MS,
            jitterFactor = 1.0,
            hasUsageAccess = true,
            queryRows = { sampleRows(2) },
            transportFactory = { transport },
            onError = {}
        )
        assertFalse(fail1.authPaused)
        assertEquals(1, fail1.consecutiveFailures)
        assertEquals(T0 + INITIAL_RETRY_MS, fail1.nextRetryEligibleAtMs)
        assertEquals(1, transport.invocations)

        // 10s tick before 30s deadline must not invoke transport
        coordinator.runScheduledTick(
            config = cfg,
            nowMs = T0 + TICK_MS,
            intervalMs = DEBUG_INTERVAL_MS,
            jitterFactor = 1.0,
            hasUsageAccess = true,
            queryRows = { sampleRows(2) },
            transportFactory = { transport },
            onError = {}
        )
        assertEquals(1, transport.invocations)

        // Recovery via zero-row Success(0) at deadline clears transient failure state
        val recoveredZero = coordinator.runScheduledTick(
            config = cfg,
            nowMs = T0 + INITIAL_RETRY_MS,
            intervalMs = DEBUG_INTERVAL_MS,
            jitterFactor = 1.0,
            hasUsageAccess = true,
            queryRows = { emptyList() },
            transportFactory = { transport },
            onError = {}
        )
        assertFalse(recoveredZero.authPaused)
        assertEquals(0, recoveredZero.consecutiveFailures)
        assertEquals(T0 + INITIAL_RETRY_MS, recoveredZero.lastSuccessAtMs)
        assertEquals(1, transport.invocations)
    }

    @Test
    fun scenarioJ_singleThreadExecutorSerialization_preventsConcurrentOverlap() {
        val coordinator = UsageSyncCoordinator()
        val cfg = testConfig("serial")
        val inFlight = AtomicInteger(0)
        val maxConcurrent = AtomicInteger(0)
        val transport = FakeDeviceUsageTransport().apply {
            nextAction = { rows ->
                val active = inFlight.incrementAndGet()
                maxConcurrent.updateAndGet { prev -> maxOf(prev, active) }
                inFlight.decrementAndGet()
                rows.size
            }
        }
        val executor = Executors.newSingleThreadExecutor()
        try {
            val f1 = executor.submit {
                coordinator.runScheduledTick(
                    config = cfg,
                    nowMs = T0,
                    intervalMs = DEBUG_INTERVAL_MS,
                    hasUsageAccess = true,
                    queryRows = { sampleRows(1) },
                    transportFactory = { transport },
                    onError = {}
                )
            }
            val f2 = executor.submit {
                coordinator.runRequestUsage(
                    nowMs = T0 + 1_000L,
                    hasUsageAccess = true,
                    queryRows = { sampleRows(1) },
                    transport = transport,
                    onError = {}
                )
            }
            val f3 = executor.submit {
                coordinator.runSyncPolicy(
                    nowMs = T0 + 2_000L,
                    applyPolicy = { true },
                    hasUsageAccess = true,
                    queryRows = { sampleRows(1) },
                    transport = transport,
                    onError = {}
                )
            }
            f1.get(5, TimeUnit.SECONDS)
            f2.get(5, TimeUnit.SECONDS)
            f3.get(5, TimeUnit.SECONDS)
            assertEquals(1, maxConcurrent.get())
            assertEquals(3, transport.invocations)
        } finally {
            executor.shutdownNow()
        }
    }
}
