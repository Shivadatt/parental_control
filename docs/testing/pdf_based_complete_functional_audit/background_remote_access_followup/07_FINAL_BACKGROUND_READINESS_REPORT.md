# 07 — Final Background Readiness Report

**Audit date:** 2026-11-27  
**Repository:** `D:\parentcontrol_app`, branch `main`  
**Baseline HEAD:** `03a2f7084bd09b131b5d91d1c64fcb94e45eac6b`  
**Installed app:** `com.parentcontrol.parent_control`, version `1.0.0` (1), target SDK 36  
**Parent:** P0 emulator, Android 17 / API 37  
**Child:** C0 Realme RMX2161, Android 12 / API 31  
**Backend access:** `UNAVAILABLE_NO_AUTHORIZED_INTERFACE`

## 1. Final verdict

**Background operation: PARTIALLY VERIFIED.**  
**Parent-initiated remote access: PARTIALLY VERIFIED.**  
**Full PDF parity: NOT ESTABLISHED.**

The installed build demonstrated native Guardian and Location foreground-service continuity during normal Home backgrounding and during the observed screen-off window on the tested Realme device. Parent Dashboard/Devices changed automatically, while Device Detail, Location, and Screen Time required a fetch for the sampled values. A Parent could create real audio/video requests, and consented camera video produced changing nonblack Parent-rendered frames. Explicit Accept alone did not start capture; separate Join was required. Parent End on the active audio session released Child native capture promptly in this run.

Automatic incoming-request presentation while the Child remained untouched was not observed. Recents removal, reboot recovery, controlled usage upload, network-interruption behavior, direct backend heartbeat/terminal receipt, Android privacy-indicator visibility, and actual audible audio/RTP progression remain blocked or unproven. No full background-readiness or PDF-parity claim is made.

## 2. Official result summary

| Case | Status | Concise result |
|---|---|---|
| BG-01 | PARTIAL | Guardian/Location continuity and Parent last-seen changes verified; backend heartbeat receipt unproven |
| BG-02 | BLOCKED | Actual Recents task removal not achieved; post-removal survival NOT TESTED |
| BG-03 | PARTIAL | Screen-off service continuity verified; controlled usage upload blocked and in-window fresh fix unproven |
| BG-04 | PARTIAL | Five Parent refresh surfaces verified; backend correlation incomplete and BG-04-NI blocked |
| BG-05 | BLOCKED | No authorized reboot/boot simulation |
| RA-01 | PARTIAL | Request created; no automatic presentation during 98.567 s untouched window |
| RA-02 | PARTIAL | Consent gating, native capture, and changing frames verified; privacy-indicator visibility unproven |
| RA-03 | PARTIAL | Audio capture/FGS/playback state verified; audible content/RTP and automatic delivery unproven |
| RA-04 | PASS | First full Child native-clean observation 5.709 s after Parent End; three clean-hold samples |
| RA-05 | PASS | Child Stop sharing independently released local capture; exact full-cleanup timing not measured |
| RA-06 | NOT IMPLEMENTED | No MediaProjection/screen-mirroring workflow |

**Mechanical totals:** PASS **2**, PARTIAL **6**, FAIL **0**, BLOCKED **2**, NOT TESTED **0**, NOT IMPLEMENTED **1**, NOT APPLICABLE **0**. The authoritative machine-readable result is [BACKGROUND_RUNTIME_MATRIX.json](BACKGROUND_RUNTIME_MATRIX.json).

## 3. Direct answers to the mandatory readiness questions

### 3.1 Can the Child app remain out of the foreground while normal background monitoring continues?

**Partially verified on the tested Realme Android 12 device.** During BG-01's 780-second normal Home window, Guardian and Location were present/foreground at all 13 checkpoints, C0 never became HAVEN foreground, and Parent Dashboard absolute last-seen values advanced without manual refresh. During BG-03's 720-second screen-off window, both services were present/foreground at all 12 checkpoints. Successful backend heartbeat receipt and exact propagation remained unavailable, so this is not proof of every monitoring path or every OEM/network condition.

### 3.2 Does removing the Child task from Recents stop the background services?

**Unknown; BG-02 is BLOCKED.** The HAVEN task card remained after two verified normal swipe attempts. No post-removal observation began. Guardian/Location survival after actual task removal is NOT TESTED. No force-stop, Clear all, OEM cleaner, or settings action was used, and task removal must not be equated with force-stop.

### 3.3 Does screen-off operation continue to report fresh data?

**Service continuity yes; fresh in-window acquisition not proven; controlled usage upload blocked.** Guardian/Location remained foreground throughout the 12-minute screen-off window. Location displayed after the window had recorded/received timestamps after `t0`, but those later observations do not prove a fix inside the window or the screen state at the later capture. The visible usage upload predated `t0`; no natural post-`t0` upload was proven. `Request device sync` was never tapped because it would create a command prohibited by the authoritative brief.

### 3.4 Can Parent initiate a supported remote session while the Child app is backgrounded?

**Yes for request creation; not for automatic Child presentation.** RA-01 and RA-03 created real video/audio requests through the normal Parent UI while C0 was backgrounded. The Child had to be opened manually before the pending request became visible and could be accepted. This proves Parent-side initiation, not zero-touch delivery.

### 3.5 Does the Child receive the incoming request without manually opening the app?

**Not proven; automatic presentation was not observed.** C0 remained untouched for 98.567 s in RA-01 and 86.515 s in RA-03. Neither window produced an automatic HAVEN foreground transition or a new incoming-request notification. Both pending requests became visible after manual reopening. Current source uses Child Flutter polling, not FCM/push, and cannot wake a stopped process.

### 3.6 Which Child approval and Android system approval steps are required?

**Child session consent:** visible **Accept**, followed by a separate visible **Join** action. Accept alone left camera/microphone capture off in both video and audio runs.  
**Android approvals:** existing camera/microphone grants were reused and no new runtime permission prompt appeared. These grants were not treated as session consent. Android privacy-indicator visibility was not proven on the tested OEM skin. Microphone foreground-service notification state was proven. Screen mirroring/MediaProjection consent is not implemented.

### 3.7 Does Parent End promptly stop actual Child camera/microphone capture?

**Verified for the tested active audio session; not generalized.** Parent End was confirmed at `2026-11-27T09:20:30.024Z`. The Child microphone stop event was estimated at `2026-11-27T09:20:32.757Z` (2.733 s). Parent native clean was first observed at 5.402 s; full Child native clean was first observed at `2026-11-27T09:20:35.733Z` (5.709 s), with camera, microphone, playback, and AudioAssistanceService clean. Clean state held for three samples. Historical BUG-001's approximately 51–52 s behavior was not reproduced, but one non-recurrence does not prove resolution in all conditions.

Child Stop sharing was tested separately in RA-05. Microphone stop was estimated at 1.111 s; the first independent full-clean observation occurred 546.340 s later because high-rate sampling did not begin immediately. Exact full camera/service teardown timing is therefore not claimed.

### 3.8 Does the same behavior work on the tested Realme Android 12 device?

**Yes only for the behaviors directly observed on C0.** This includes Guardian/Location continuity during the recorded Home/screen-off windows, explicit consent gating, native camera/microphone/FGS state, changing Parent-rendered video, Child Stop sharing cleanup, and the measured RA-04 audio teardown. Recents survival, reboot recovery, automatic request presentation, OEM-setting variants, restrictive networks, and all-device behavior remain unknown.

### 3.9 Which results are proven, partial, blocked, or not implemented?

The authoritative breakdown is **2 PASS, 6 PARTIAL, 2 BLOCKED, 1 NOT IMPLEMENTED**, with no FAIL and no official case wholly NOT TESTED. Detailed blocked/unproven sub-paths are in [06_BLOCKED_AND_NOT_TESTED_CASES.md](06_BLOCKED_AND_NOT_TESTED_CASES.md).

### 3.10 Which confirmed defects have reproducible evidence?

**No newly confirmed application defect in this follow-up.** Historical BUG-001 was not reproduced in the current audio teardown run. Historical BUG-002 was outside scope and not retested. Historical BUG-003 was not retested; current requests targeted a verified active/online Child. No TURN relay is a configuration/capability gap, and screen mirroring is NOT IMPLEMENTED; neither is converted into an unsupported application-code defect. See [05_CONFIRMED_BUGS_AND_EVIDENCE.md](05_CONFIRMED_BUGS_AND_EVIDENCE.md).

## 4. Background lifecycle findings

- Guardian is a native `dataSync` foreground service with independent HTTPS polling. Source intervals include a 10-second scheduler tick, 20-second command poll with backoff, 5-minute heartbeat, 30-minute app snapshot, and 60-minute usage upload. These source intervals are not runtime receipt proof.
- Location is a separate Child-enabled `location` foreground service. A service request cadence does not prove a new GPS fix.
- No app-level WorkManager, AlarmManager, JobScheduler, FCM/messaging service, or native incoming-request notification path was found. In-process schedulers stop with their process/service.
- Parent Dashboard and Devices poll every 60 seconds. Device Detail, Location, Screen Time usage, and Remote Assistance use fetch-on-open/manual refresh for the sampled values.
- `BootReceiver` restarts only configured Guardian when permitted; it does not restore location/audio. On Android 15+ it explicitly refuses `dataSync` boot start. Runtime recovery remains BLOCKED.
- Remote requests are created over HTTPS and discovered by Child Flutter polling: 20 seconds in the linked shell and 15 seconds in Requests while the controller is alive. This is not push delivery.

Full static lifecycle detail is in [04_SERVICE_LIFECYCLE_AND_ANDROID_LIMITATIONS.md](04_SERVICE_LIFECYCLE_AND_ANDROID_LIMITATIONS.md).

## 5. Evidence and integrity

| Authority | Result |
|---|---|
| Background evidence manifest | 159 artifacts, all SHA-256/byte counts independently verified; manifest SHA-256 `4f5069ed97d2bcc3ff2c838c918a0721dbe62d27b6cc00098e7885abd1619752` |
| Background privacy scan | PASS, zero findings; SHA-256 `711c839ef72d4f683e401a40ef75ab1d6fdb2806f39a11306633d1b23784f2a4` |
| Remote evidence manifest | 11 files, all SHA-256/byte counts independently verified; manifest SHA-256 `d65bb5a21c2edabb658e3df878cd0affbd1c09034b6ae02120c69a68d67a5ea9` |
| Remote privacy scan | PASS, zero findings across 12 report/evidence files; SHA-256 `31cdd76a2abbebd367b96fca127dbe6605280ea7546351182f612827a4854c99` |
| Whole-follow-up integrity | `EVIDENCE_MANIFEST_SHA256.json` indexes final reports, matrix, and retained evidence; self-excluding |
| Whole-follow-up privacy | `evidence/FOLLOWUP_PRIVACY_SCAN.json` plus the final folder validator |

RA-04's 5.709 s Child delay was independently recomputed from the nested `devices.C0.native` samples. The earlier 5.4 s figure belongs to P0 and is reported separately as the Parent native-clean delay.

## 6. Final safety state

**PASS at `2026-11-27T09:56:16.819Z`.** The main-agent read-only recheck found:

- P0 non-HAVEN foreground; camera, microphone, and playback inactive; no HAVEN service or notification.
- C0 non-HAVEN foreground; camera, microphone/active recording, and playback inactive; AudioAssistanceService absent.
- C0 retained only GuardianService (`4101`, `guardian_status`) and LocationTrackingService (`4202`, `location_sharing`).
- All native and notification diagnostic commands exited zero.
- No media bytes were retained. No force-stop or prohibited cleanup was used.

Evidence: `evidence/MAIN_FINAL_SAFETY_RECHECK.json`. Earlier in-app Ended/no-pending UI and native cleanup remain in `evidence/remote/RA-FINAL_R1.json` and `evidence/remote/FINAL_SAFETY_STATE.json`. Direct backend terminal receipt remains unavailable.

## 7. Safety and scope attestation

No source, manifest, Gradle, dependency, test, configuration, backend, schema, RLS, RPC, Edge Function, account, credential, pairing, permission, device-setting, network-setting, Git, build, installation, uninstall, data-clear, force-stop, reboot, or Device Owner change was performed. Existing user modifications outside this new follow-up folder were preserved. `Request device sync` was never tapped, and no command/policy/RPC/API trigger was used to manufacture evidence.

The audit stopped at evidence collection and reporting. No fix or remediation was implemented; separate owner review and authorization are required before any remediation.
