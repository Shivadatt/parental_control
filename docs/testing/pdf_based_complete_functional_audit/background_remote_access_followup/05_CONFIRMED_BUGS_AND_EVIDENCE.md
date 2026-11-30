# Confirmed Bugs and Evidence — Parent-Initiated Remote Access Follow-up

**Audit date:** 2026-11-27  
**Scope:** RA-01 through RA-06 only  
**Current newly confirmed application defects:** **None**  
**Historical BUG-001 recurrence in this run:** **Not reproduced**

## 1. Evidence boundary

This report separates current runtime proof from historical findings. The 2026-11-26 audit remains the source of the historical BUG-001/BUG-002/BUG-003 records; its timestamps, serials, raw UI, and measurements are not reused as current evidence.

Backend access was `UNAVAILABLE_NO_AUTHORIZED_INTERFACE`. No direct backend/RPC/API evidence was available or invented. Current session state is proven through normal in-app UI plus read-only native service/camera/audio observations. Media proof uses rendered-frame metrics or native playback/capture state, not server Active, ICE, service presence, or a live label alone.

## 2. Current findings

| Finding | Current status | Evidence | Classification |
|---|---|---|---|
| Automatic incoming-request presentation while Child remained untouched | Not observed in RA-01 or RA-03 | `RA-01_R1.json`, `RA-03_R1.json` | Runtime limitation / PARTIAL case result; not counted as a newly confirmed application defect |
| Accept without Join starts capture | Disproved for tested video and audio sessions | `RA-02_R1.json`, `RA-03_R1.json` | Positive consent-gating evidence |
| Parent publishes camera/microphone | Not observed | `RA-02_R1.json`, `RA-03_R1.json`, `FINAL_SAFETY_STATE.json` | Positive receive-only evidence |
| Changing nonblack Parent camera frames | Observed | `RA-02_R1.json` | Positive media evidence |
| Actual audible audio content/inbound RTP | Not proven | `RA-03_R1.json` | Evidence limitation / PARTIAL case result; not a failure |
| Child Stop sharing releases local capture | Observed independently of Parent End | `RA-05_R1.json` | Positive teardown evidence |
| Parent End promptly releases Child capture | First full clean observation 5.709 s | `RA-04_R1.json`, `RA-04_R1_SAMPLES.json` | Positive current result; historical BUG-001 not reproduced |
| Screen mirroring/MediaProjection | Absent from current UI and scoped source | `RA-06_R1.json` | NOT IMPLEMENTED; not a defect |
| TURN relay | Not configured in current live UI | `RA-02_R1.json`, `RA-03_R1.json` | Configuration/capability gap; not automatically an application-code defect |

No new defect is asserted from an evidence gap alone. In particular, missing RTP counters, denied app-scoped filesystem scans, unavailable backend receipt, and absent TURN configuration are recorded as limitations rather than converted into unsupported bug claims.

## 3. Historical BUG-001 — Delayed Child capture release after Parent End

**Historical severity:** High  
**Historical title:** Delayed Child capture release after Parent End  
**Current run result:** **NOT REPRODUCED**

### Historical finding

The prior audit measured approximately 51–52 s from Parent End confirmation to Child native clean in two independent media runs. That evidence remains historical and is not rewritten.

### Current runtime comparison

| Metric | Current RA-04 value |
|---|---:|
| Parent End confirmation | `2026-11-27T09:20:30.024Z` |
| Estimated Child microphone stop event | `2026-11-27T09:20:32.757Z` |
| Microphone stop delay | 2.733 s |
| Parent terminal UI | `2026-11-27T09:20:33.591Z` |
| First Parent native-clean observation | `2026-11-27T09:20:35.426Z` |
| First full Child native-clean observation | `2026-11-27T09:20:35.733Z` |
| Parent-confirmation-to-Child-native-clean delay | **5.709 s** |
| Transition bound | 0.000–5.709 s |
| Clean hold | Three consecutive samples |

The Child clean state included camera closed, microphone inactive, playback inactive, AudioAssistanceService absent, and only Guardian/Location services and notification channels present. Nineteen samples were collected with a 1.0 s native/activity target; full UI sampling was periodic and on the clean streak.

### Conclusion and limits

The historical 51–52 s behavior did not recur in this audio run. This is a non-recurrence, not proof that BUG-001 is resolved in every network, process, session, or media condition. Direct backend terminal acknowledgement was unavailable, and the 5.709 s value is the first-observed native-clean delay rather than an exact internal teardown timestamp.

Evidence: `RA-04_R1.json`, `RA-04_R1_SAMPLES.json`.

## 4. Historical BUG-002 — Installed-app snapshot validation

**Historical severity:** High  
**Current lane status:** **Outside RA-01–RA-06; not retested**

The historical installed-app snapshot/package-name validation defect is unrelated to Parent-initiated remote access. No installed-app upload, app-list validation, backend schema, or package identity evidence was generated in this lane. No current status change is claimed.

Historical reference: `../07_CONFIRMED_BUG_REPORT.md`.

## 5. Historical BUG-003 — Stale same-process remote-assistance target

**Historical severity:** Medium  
**Current lane status:** **Not retested; avoided by verified active-online targeting**

The current run navigated to the verified active/online Child and confirmed the merged device identity/status label before opening Remote assistance. No revoked record was used as a request target. This does not disprove or resolve the historical same-process revoked-to-active lifecycle defect; it only documents that the current requests were sent to the verified active Child.

Evidence: `RA-01_R1.json`, `00_BASELINE.json`.

## 6. Child Stop sharing evidence independent of Parent End

RA-05 is intentionally separate from RA-04:

- Actual Child **Stop sharing** confirmation: `2026-11-27T08:52:59.401Z`.
- Estimated microphone stop event: `2026-11-27T08:53:00.512Z` (1.111 s).
- Parent state at `2026-11-27T08:53:13.970Z`: server session still open, **Connecting media / Video not live**, Parent playback still active.
- First independent full Child clean observation: `2026-11-27T09:02:05.741Z`.
- Parent End happened later at `2026-11-27T09:04:22.817Z`; it was not used to infer the earlier Child cleanup.

The exact full camera/microphone/service cleanup delay is not claimed because high-rate native sampling did not begin immediately after Stop sharing. The separate audio event timestamps microphone release; the later native sample proves full local cleanup.

Evidence: `RA-05_R1.json`.

## 7. Evidence inventory and proof standard

| File | Purpose |
|---|---|
| `00_BASELINE.json` | Read-only device/app/permission/service/clock baseline; backend unavailability |
| `RA-01_R1.json` | Background video request, untouched no-open observation, manual pending discovery |
| `RA-02_R1.json` | Consent gating, native camera/microphone/FGS, changing frame metrics, Parent receive-only state |
| `RA-03_R1.json` | Separate audio request, untouched background observation, Accept/Join, microphone/FGS/playback |
| `RA-04_R1.json` | Parent End actions, pre-End state, calculated cleanup result |
| `RA-04_R1_SAMPLES.json` | Approximately one-second native/activity cleanup samples and periodic UI surfaces |
| `RA-05_R1.json` | Actual Child Stop sharing and independent local cleanup |
| `RA-06_R1.json` | Current UI reference and 186-file MediaProjection/screen-capture source scan |
| `RA-FINAL_R1.json` | Final no-active/no-pending UI checks and return to Home |
| `FINAL_SAFETY_STATE.json` | Final native/service/notification/permission/clock proof |
| `PRIVACY_SCAN.json` | Sanitization and prohibited-data scan result |
| `EVIDENCE_MANIFEST_SHA256.json` | Per-file SHA-256, capture source/time, surface/case, and sanitation note; excludes itself |

Raw UI XML, screenshots, notification bodies, media bytes, signalling payloads, and raw device identifiers are not retained. UI evidence is allowlisted to audit/consent labels and bounds. Frame evidence retains only numeric metrics and signatures. Notification evidence retains only HAVEN package/channel/ID/foreground metadata.

## 8. Final safety and privacy statement

Final safety status is **PASS** at `2026-11-27T09:23:36.782Z`:

- No active or pending remote session/card remained in the current Parent/Child UI.
- P0 camera, microphone, and playback were inactive; no HAVEN foreground service or notification remained.
- C0 camera, microphone/active recording, and playback were inactive; AudioAssistanceService was absent.
- C0 retained only GuardianService (`4101`, `guardian_status`) and LocationTrackingService (`4202`, `location_sharing`).
- Both devices were left on normal Home. No force-stop or prohibited cleanup was used.
- No media bytes were retained. App-scoped filesystem scans were denied, so historical recording-file absence is not independently claimed; active recording is proven inactive.
- No source/config/Git/account/pairing/permission/setting/network/backend/Device Owner changes were made.

The manifest and privacy scan are the integrity/sanitation authority for the retained evidence files. `PRIVACY_SCAN.json` is **PASS** with zero findings across the two assigned reports and retained evidence. `EVIDENCE_MANIFEST_SHA256.json` lists 11 evidence files; all 11 SHA-256 values were recomputed and verified with no missing files or mismatches.
