# Source Trace and Root Cause Analysis

**Audit date:** 2026-11-27  
**Method:** runtime-first tracing; source used only after observed behavior.  
**Remediation:** none.  
**Causation rule:** “observed” means directly evidenced at runtime; “consistent with” means source-supported hypothesis; “not proven” means a required timestamp/log/measurement is absent.

Source locations refer to the reviewed checkout and are included to make future verification reproducible. The final Git/confinement record is `evidence/final_verification.json`.

## 1. Confirmed defect traces

### BUG-001 — Delayed Child capture release after Parent End

#### Runtime observation

- Parent End confirmation and Child clean-state timestamps were captured independently.
- Video delay: **52.624 s**.
- Audio delay: **51.051 s**.
- Child Stop sharing video delay: **1.759 s**.
- Delayed release affected local capture/service state. Continued transmission was not established.

#### Dart terminal-state path

`lib/features/remote_assistance/remote_session_controller.dart:787-814` observes the session model and schedules teardown for terminal status:

```dart
if (current.status.isTerminal) {
  _stopSignalWatch();
  _stopTicker();
  _stopPermissionWatch();
  _stopStatsSampling();
  unawaited(_teardownMedia());
  return;
}
```

This makes Dart local teardown dependent on receiving an authoritative terminal session state. The path is **not** triggered directly by the Parent's End button gesture.

`remote_session_controller.dart:2494-2561` serializes `_teardownMedia()` with `_teardownFuture`. `_teardownMediaOnce()` detaches the peer/local stream, closes and disposes the peer, stops local tracks and, for the Child role, invokes the native-service stop path.

`remote_session_controller.dart:2570-2592` attempts to stop AudioAssistanceService, subject to a 5-second active-session check and a 5-second stop timeout. Exceptions are intentionally treated as best effort.

#### Native independent watchdog

`android/app/src/main/kotlin/com/parentcontrol/parent_control/AudioAssistanceService.kt:108-121` defines:

```kotlin
private const val SESSION_WATCHDOG_INTERVAL_MS = 15_000L
private const val CAPTURE_WATCH_INTERVAL_MS = 15_000L
const val CAPTURE_HEARTBEAT_TIMEOUT_MS = 45_000L
private val OPEN_SESSION_STATUSES = setOf("requested", "accepted", "active")
```

`AudioAssistanceService.kt:270-278` stops only when a nonblank status is outside the open set:

```kotlin
val normalized = status?.trim()?.lowercase(Locale.ROOT)
if (normalized.isNullOrEmpty()) return WatchdogDecision.KEEP_RUNNING
return if (normalized in OPEN_SESSION_STATUSES) {
    WatchdogDecision.KEEP_RUNNING
} else {
    WatchdogDecision.STOP
}
```

`AudioAssistanceService.kt:703-723` schedules session-state polling every 15 seconds. `AudioAssistanceService.kt:742-778` posts `session_state`, but a transport exception returns without stopping; malformed/blank status also keeps running.

The capture watchdog has a separate 45-second heartbeat threshold (`AudioAssistanceService.kt:208-219`). The native service does not directly own or stop the WebRTC microphone track.

#### Realtime dependency

`lib/data/repositories/supabase_remote_session_repository.dart:196-206` subscribes to RemoteSession insert/update events. `supabase_remote_session_repository.dart:323-398` forwards row changes, but channel errors/timeouts emit errors; there is no periodic server re-fetch inside that stream.

#### Assessment

**Observed:** approximately 51–52-second delay in two Parent-End runs; prompt Stop-sharing release.

**Consistent with:** terminal-state observation was delayed until a native watchdog or reconnect path obtained terminal state.

**Not proven:** which of the following caused the delay:

1. delayed Child Realtime terminal update;
2. Dart route/controller state not disposed at the expected time;
3. native session polling status transport error/blank response;
4. native capture watchdog;
5. asynchronous track/peer teardown queuing.

No correlated server acknowledgement, Child Realtime-observation timestamp, watchdog decision log or binder-stop timestamp was retained. A single exact cause must not be asserted.

#### Why Stop sharing is an important comparison

The Child Stop sharing action produced cleanup in 1.759 seconds, showing that local capture **can** be stopped promptly. Parent End adds a cross-device server-state transition and potentially a different controller/native lifecycle path. This comparison rules out “teardown always takes about 52 seconds,” but does not isolate the specific delay.

### BUG-002 — Whole installed-app snapshot rejected

#### Runtime observation

- Child enumeration: 343 packages.
- Server-compatible: 341.
- Invalid: 2, both without a required dot-separated segment.
- Parent: “No app snapshot reported”; snapshot-dependent picker unavailable.

#### Producer path

`android/app/src/main/kotlin/com/parentcontrol/parent_control/InstalledApps.kt:15-42` loads package-manager entries. It does not locally validate every returned name against the server contract.

`GuardianService.kt:532-554` takes up to 500 entries and posts them to `device-telemetry` with `action=apps_upload`.

#### Server path

`supabase/functions/_shared/validation.ts:9` defines:

```ts
export const PACKAGE_RE = /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$/;
```

`validation.ts:212-222` applies it through `readPackageName()` and throws a 400 on any invalid value.

`supabase/functions/device-telemetry/index.ts:372-375` validates every app entry before replacement. Therefore one invalid entry prevents the batch from being stored.

#### Assessment

**Confirmed cause:** producer/validator contract mismatch combined with all-or-nothing batch validation. This is not a Device Owner or enforcement issue.

The audit deliberately retained no package identities. The exact values are unnecessary to establish the regex mismatch and would expose unrelated application metadata.

### BUG-003 — Stale same-process device target

#### Runtime isolation

- Revoked record → request: 403 device-not-active, expected fail-closed behavior.
- Same-process revoked→active navigation → request: stale revoked ID reused.
- Cold process → active card → request: Child received it.

This isolates the failure to Parent same-process navigation/controller state.

#### Route/controller path

`lib/features/devices/device_detail_page.dart:460-462` passes `device.id` into the Remote assistance route.

`lib/features/remote_assistance/remote_assistance_binding.dart:11-18` captures the arguments in the controller constructor through `Get.lazyPut(..., fenix: true)`.

`lib/features/remote_assistance/remote_session_controller.dart:68-85` submits the controller-held `deviceId`.

`supabase/functions/_shared/auth.ts:269-290` rejects non-active device status with 403, so server authorization is correct.

#### Assessment

**Consistent with:** GetX route reuse retained the old controller instance or constructor target while route arguments changed.

**Not proven:** exact GetX disposal timing or smart-management transition. No explicit lifecycle timestamp was logged. The cold/warm contrast and runtime stale-target error are sufficient to confirm the defect but not its exact framework-level mechanism.

## 2. Media and network interpretation

### TURN absence

`supabase/functions/_shared/turn.ts:84-92` returns `turn_configured: false` plus a warning when TURN URL/secret is absent. Both media sessions displayed the resulting “Relay not configured” warning.

This is a confirmed **configuration gap**, not a demonstrated media failure on the tested network. STUN-based media succeeded there; restrictive-network reachability was not tested.

### Consent and role separation

- Parent created an offer and was receive-only.
- Child camera/microphone began only after visible Accept followed by Join.
- Parent native capture/recording was not observed.
- Nonblack, varying Parent-rendered video-frame metrics support actual media reception, not merely signalling or server Active state.
- Audio reached live/playback state, but no harmless spoken phrase or direct inbound RTP counter was captured. Audio content fidelity remains an evidence gap.

### Screen mirroring is not camera video

Camera-frame evidence must not be reused to pass MediaProjection/screen-mirroring tests. No HAVEN screen-mirroring/recording workflow was located, and no corresponding runtime UI was exercised.

## 3. Device authority and policy interpretation

### Device Admin is not Device Owner

The Child has Device Admin enabled. Device Owner is unavailable and provisioning was prohibited. Therefore:

- visible policy storage and status rendering can be tested;
- actual app suspension, quota blocking, bedtime enforcement and block-all enforcement cannot be claimed;
- those cases remain BLOCKED, not PASS and not automatically NOT IMPLEMENTED.

### Wording tension, not proven enforcement defect

- `lib/data/models/device.dart:247` labels an enforced policy as “Enforced on device.”
- `lib/features/child/tabs/child_rules_tab.dart:70-75` says “Not enforceable on this phone” without Device Owner.
- `lib/features/screen_time/screen_time_controller.dart:467-480` distinguishes pending/enforced/failed/unsupported-advisory states.

The wording could overstate capability in one surface. Because no configured-rule enforcement run was authorized/available, this is recorded as a semantic concern, not a fourth confirmed bug.

## 4. Location interpretation

`lib/features/location/location_controller.dart:61-90` shows that `load(refresh: true)` reloads cached latest location and history from the repository. It does not issue a command for a new Child GPS fix.

Accordingly:

- provider activity,
- accepted upload,
- Parent receipt,
- and a post-button increase in freshness

are separate assertions. The audit never used a Parent Refresh alone to claim fresh acquisition. Later 13:37 uploads do not prove that upload occurred inside the earlier BG-06 screen-off interval.

Safe-zone creation, list/edit, toggle and persistence were runtime-tested. Physical boundary crossing was BLOCKED by unsafe vehicle travel and unavailable safe control of provider movement.

## 5. Installed-app list and inventory semantics

The Parent no-snapshot failure is explained by BUG-002. A database policy row, permitted action or button is not evidence of package inventory completeness. The 341/343 server-compatible comparison was derived from sanitized aggregate metadata and did not retain package names.

## 6. Final-state interpretation

At the last available measurement:

- Child was on Launcher, screen awake, normal/default network, Wi-Fi/mobile enabled, airplane mode off, low power off.
- GuardianService and LocationTrackingService were running.
- `camera_open=false`, no camera package in active clients, `recording_active=false`, `playback_active=false`.
- Camera/microphone app-ops remained allowed; grants are not active-capture proof.
- AudioAssistanceService was absent.
- Parent emulator was offline after disk-space pressure; its final UI/native state could not be freshly measured.

These facts support a clean **Child** post-audit state. FIN-01 is PARTIAL because both-end final verification could not be completed.

## 7. Root-cause boundaries for future work

| Claim | Strength |
|---|---|
| Whole app snapshot rejection cause | Confirmed source/runtime contract mismatch |
| Stale same-process device target | Confirmed defect; GetX mechanism inferred |
| Parent-End cleanup delay | Confirmed defect; exact runtime branch unresolved |
| No TURN | Confirmed configuration absence |
| Device Owner enforcement unavailable | Confirmed capability limit |
| Location Refresh requests new GPS | Contradicted by source path |
| Camera video proves screen mirroring | Invalid inference |
| Session Active/signalling proves media | Invalid inference |
| Parent final state clean | Not verified after emulator shutdown |

No source or runtime remediation was attempted as part of this audit.
