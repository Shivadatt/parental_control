# Confirmed Bug Report

**Audit dates:** 2026-11-26 through 2026-11-27  
**Confirmed application defects:** 3  
**Remediation performed:** none  
**Evidence standard:** runtime contradiction observed on the installed dual-role APK; source trace supports but does not replace runtime proof.

## 1. Severity summary

| ID | Severity | Title | Affected official tests | Repeatability |
|---|---|---|---|---|
| BUG-001 | High | Delayed Child capture release after Parent End | CAM-07, AUD-06, BG-03, BG-04 | Observed in 2 independent media runs |
| BUG-002 | High | Installed-app snapshot rejected wholesale by package-name validation | APP-01, APP-02 | Observed on Child upload and Parent absence |
| BUG-003 | Medium | Same-process remote assistance can retain a stale revoked device target | CAM-01, AUD-01 | Isolated by cold-start versus same-process navigation |

Configuration/capability gaps are listed separately in Section 5 and are not automatically counted as application defects.

## 2. BUG-001 — Delayed Child capture release after Parent End

**Severity:** High  
**Category:** Privacy / session teardown / media lifecycle  
**Status:** Confirmed; eventual cleanup occurred.

### Summary

After the Parent confirmed End, Child camera/microphone capture and/or recording plus AudioAssistanceService remained active for approximately 51–52 seconds. The Child Stop sharing path, by contrast, released video capture in 1.759 seconds.

### Environment

- Parent: `emulator-5554`, Android 17/API 37, HAVEN 1.0.0 (1).
- Child: `5HXWRGQ4IFU8WS4T`, RMX2161, Android 12/API 31, HAVEN 1.0.0 (1).
- Existing active device, explicit Child Accept then Join, Parent receive-only.
- Tested network had STUN but no TURN relay.

### Reproduction record

| Run | Parent End confirmation | Child native clean | Delay | Evidence |
|---|---|---|---:|---|
| Video | `2026-11-26T16:38:25+05:30` | `2026-11-26T16:39:18+05:30` | **52.624 s** | `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json` |
| Audio | `2026-11-26T16:42:53+05:30` | `2026-11-26T16:43:44+05:30` | **51.051 s** | `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` |
| Child Stop sharing — video | Visible Stop confirmation | Native clean | **1.759 s** | `evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json` |

### Expected

Once the Parent confirms End, Child local capture and the microphone foreground service should stop promptly, with clear terminal state on both ends.

### Actual

Child capture/service remained active after Parent confirmation and stopped only after roughly one 15-second native watchdog interval plus polling/processing delay. Both sessions eventually reached clean state.

### Impact

The Child's privacy/stop expectation is not met promptly. The evidence proves delayed local capture release; it does **not** prove continued media transmission after Parent End.

### Root-cause status

The exact runtime cause is unresolved. Dart tears down only after observing terminal session state; the native service independently polls every 15 seconds and treats transport errors/blank status as unknown. The 51–52 second measurements are consistent with a watchdog-bound release, but no server acknowledgement timestamp or watchdog log proves which path fired. See `09_SOURCE_TRACE_AND_ROOT_CAUSE_ANALYSIS.md`.

### Validation required after any future fix

- Repeat at least three video and three audio Parent-End runs.
- Record Parent confirmation, server terminal acknowledgement, Child Realtime observation, track stop, service stop and native clean timestamps separately.
- Confirm no regression in Child Stop sharing, background operation or consent gating.

## 3. BUG-002 — Installed-app snapshot rejected wholesale

**Severity:** High  
**Category:** Data ingestion / producer-validator contract  
**Status:** Confirmed.

### Summary

The Child uploaded its installed-app list, but the server rejected the whole batch because two package names failed the server package-name regex. Parent consequently showed no installed-app snapshot.

### Runtime evidence

Child Settings displayed **“App list upload failed: apps[14].package_name is not a valid Android package name.”** A sanitized comparison found:

| Metric | Value |
|---|---:|
| Installed packages enumerated | 343 |
| Accepted by server regex | 341 |
| Rejected | 2 |
| Rejected single-segment names | 2 |
| Package identities retained | false |

Parent Restrictions showed **“No app snapshot reported”** and the Allowed-app picker refused selection because no snapshot existed.

Evidence: `evidence/lane4/L4_030_child_settings_scrolled.ui.txt`, `L4_011_restrictions_bottom.ui.txt`, `L4_012_allowed_picker.ui.txt`, and `L4_031_child_package_validation_summary.json`.

### Expected

The Child should send a server-compatible snapshot, or the producer and validator should agree on handling OEM/package-manager entries. A malformed entry should not silently prevent the entire inventory-dependent feature family unless that all-or-nothing behavior is an explicit validated contract with useful recovery.

### Actual

`InstalledAppsProvider.load()` enumerates package-manager entries without local package-name validation. The server validates every entry before replacement and throws on the first invalid name, rejecting the complete snapshot.

### Impact

Installed-app inventory, inventory search/completeness and the snapshot-dependent Allowed-app picker are unavailable. Device Owner enforcement is a separate blocker and is not used to explain this failure.

### Root cause

Confirmed contract mismatch:

- Producer: `android/app/src/main/kotlin/com/parentcontrol/parent_control/InstalledApps.kt:15-42`.
- Upload: `android/app/src/main/kotlin/com/parentcontrol/parent_control/GuardianService.kt:532-554`.
- Validator: `supabase/functions/_shared/validation.ts:9,212-222`.
- All-or-nothing validation: `supabase/functions/device-telemetry/index.ts:372-383` and subsequent replacement logic.

No package identities are retained in the report or evidence.

### Validation required after any future fix

- Repeat upload on the same Child and confirm accepted count, Parent snapshot count and picker availability.
- Verify malformed entries are filtered or handled according to an explicit contract without retaining unrelated identities.
- Confirm no duplicate/oversize regression and no change to Device Owner semantics.

## 4. BUG-003 — Stale same-process remote-assistance target

**Severity:** Medium  
**Category:** Navigation / dependency lifecycle / request targeting  
**Status:** Confirmed; server authorization remained intact.

### Summary

Within one Parent process, navigating from a revoked device record to the active device could submit the stale revoked device ID. A cold Parent process selecting the active card worked.

### Runtime record

- Revoked record request: **“Request failed The device is not active.”** This is expected backend fail-closed behavior.
- Same-process revoked→active navigation: stale revoked target reused; request failed.
- Cold Parent process→active card: request reached the background Child for both video and audio.

Evidence: `03_remote_access_results.md`; `evidence/lane4/L4_032_cold_parent_waiting.ui.txt`, `L4_032_cold_child_result.ui.txt`, and same-process/stale-target artifacts recorded in the lane-4 inventory.

### Expected

Each Remote assistance route should submit the `deviceId` of the device selected immediately before navigation.

### Actual

The controller could retain the first constructor argument across route reuse. Cold start removed the stale state, which isolated the problem to same-process lifecycle rather than backend delivery or Child connectivity.

### Impact

Parent requests fail with confusing authorization errors and require a process restart/workaround. No unauthorized device access occurred; the server correctly rejected the stale revoked ID.

### Root-cause status

Likely GetX route/controller lifetime mismatch. `RemoteAssistanceBinding` uses `Get.lazyPut(..., fenix: true)` and captures route arguments in the constructor; `requestSession()` submits the controller-held `deviceId`. Exact GetX disposal timing was not logged, so the source trace identifies a credible lifecycle mismatch rather than a proven dispose timestamp.

### Validation required after any future fix

- Repeat revoked→active→revoked→active navigation in one process.
- Assert the requested device ID at the UI/controller boundary without exposing it in retained evidence.
- Confirm cold and warm starts behave identically and revoked records still receive 403.

## 5. Not counted as confirmed application defects

| ID | Classification | Reason |
|---|---|---|
| CONFIG-001 | Configuration gap | No TURN relay configured; media worked on the tested network, restrictive-network reliability untested |
| LIMIT-001 | Capability limit | Device Admin only; Device Owner unavailable and provisioning prohibited |
| ENV-001 | Final verification limitation | Parent emulator shut down after disk-space pressure; current Parent final state unavailable |
| — | Evidence gap | No direct RTP counters, harmless audio phrase, audio-only Stop run, controlled background usage upload or physical geofence transition |
| — | Semantic concern | “Enforced on device” wording coexists with Device Owner warnings; no configured-rule run proves an enforcement defect |

## 6. Safety and remediation statement

No application/source, Kotlin, manifest, Gradle, dependency, backend, schema/RLS/RPC/Edge Function, account, pairing, permission, credential, zone, policy, alert or Git mutation was performed. No Device Owner provisioning, export, deletion, purge, uninstall/reinstall, factory reset, network manipulation or covert capture occurred. Existing accounts, family, pairing, permissions, device credentials, server records and `QA_Test_Zone_Live` were preserved.
