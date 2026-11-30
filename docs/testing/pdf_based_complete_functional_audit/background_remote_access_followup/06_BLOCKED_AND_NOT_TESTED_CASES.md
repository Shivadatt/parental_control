# 06 — Blocked, Unproven, and Not-Tested Cases

**Audit date:** 2026-11-27  
**Scope:** Focused BG-01–BG-05 and RA-01–RA-06 follow-up only  
**Backend access:** `UNAVAILABLE_NO_AUTHORIZED_INTERFACE`

## 1. Classification rule

- **BLOCKED** means a required safe condition, authorization, capability, or observable precondition was unavailable. No prohibited workaround was used.
- **NOT TESTED** means the affected behavior was not executed. A source path, historical result, service presence, swipe attempt, or server label is not a runtime result.
- **PARTIAL** means some required behavior was directly verified while an important sub-path remained unproven.
- **NOT IMPLEMENTED** means no corresponding product workflow exists; it is not counted as a failed implementation test.

No official case is wholly NOT TESTED. Several mandatory sub-paths are NOT TESTED or unproven within PARTIAL/BLOCKED cases, and those boundaries are listed below.

## 2. Official blocked cases

| Case | Status | Exact blocker | What was attempted safely | What remains unknown |
|---|---|---|---|---|
| BG-02 — Recents removal | BLOCKED | The HAVEN task card could not be removed by two verified normal swipe attempts; no post-removal precondition existed | Verified the card, attempted one rightward and one longer leftward swipe, then stopped | Guardian/Location survival, heartbeat, telemetry, and Parent propagation after actual normal task removal |
| BG-05 — reboot recovery | BLOCKED | No approved non-destructive reboot or boot-simulation procedure existed | Read-only static inspection of `BootReceiver` and service declarations | Runtime boot completion, persisted configuration, notification behavior, Guardian recovery, and Realme autostart behavior |

BG-02 is not a product FAIL. Executing a swipe without proving task removal does not verify the product outcome. BG-05 is not a source-based PASS. `BootReceiver.kt` presence does not prove runtime recovery.

Evidence: [02_BACKGROUND_OPERATION_TEST_CASES.md](02_BACKGROUND_OPERATION_TEST_CASES.md), [04_SERVICE_LIFECYCLE_AND_ANDROID_LIMITATIONS.md](04_SERVICE_LIFECYCLE_AND_ANDROID_LIMITATIONS.md), [11_AGENT_2_BACKGROUND_RUNTIME_RESULTS.md](11_AGENT_2_BACKGROUND_RUNTIME_RESULTS.md), `evidence/background/BG-02_R1/03_stop.json`.

## 3. Blocked or unproven sub-paths within official cases

| Case / sub-path | Classification | Evidence boundary | Why no stronger claim is made |
|---|---|---|---|
| BG-01 — accepted backend heartbeat and exact propagation | Unproven within PARTIAL | Guardian/Location continuity and Parent Dashboard last-seen changes were observed; no authorized backend receipt series was available | Parent UI timestamps cannot substitute for backend heartbeat receipt or exact server-to-render timing |
| BG-03 — controlled usage upload | BLOCKED within PARTIAL | Screen-off service continuity and safe observations were completed | `Request device sync` would create a command; the authoritative Agent-2 brief prohibited it. No command, policy save, RPC/API, or substitute trigger was used |
| BG-03 — fresh location acquisition inside the observation window | Unproven within PARTIAL | Location displayed after the window was fresh relative to `t0` | The later display does not prove a fix occurred inside the 12-minute screen-off window or prove screen state at the later capture |
| BG-03 — natural post-`t0` usage upload | NOT VERIFIED within PARTIAL | The visible pre-refresh upload predated `t0`; one refresh changed aggregate values but did not expose a newer upload timestamp | A changed aggregate or upload label alone does not prove a controlled upload or new user activity |
| BG-04-NI — temporary network interruption | BLOCKED within BG-04 PARTIAL | No natural interruption occurred | Airplane mode, Wi-Fi, mobile data, data saver, router, and other network/device settings were not changed |
| BG-04 — backend receipt-to-render correlation | Unproven within PARTIAL | Five Parent surfaces and their polling/fetch behavior were observed | No authorized backend receipt series was available |
| RA-01 — automatic incoming-request presentation | Unproven within PARTIAL | A real video request was created and C0 remained untouched for 98.567 s | No automatic HAVEN foreground transition or new incoming-request notification appeared; the pending request became visible only after manual reopening |
| RA-02 — Android privacy-indicator visibility | Unproven within PARTIAL | Native camera/microphone state, audio FGS, and changing Parent frames were proven | The tested top-right green-pixel proxy was zero/unchanged; indicator visibility on this OEM skin was not proven |
| RA-02 — direct inbound RTP counters | Unavailable within PARTIAL | Three nonblack Parent-rendered frame samples had distinct signatures | Rendered frames prove changing video content, but no direct transport counters were available |
| RA-03 — automatic incoming-request presentation | Unproven within PARTIAL | A separate audio request was created and C0 remained untouched for 86.515 s | No automatic presentation appeared before manual reopening |
| RA-03 — actual audible content / inbound RTP progression | Unproven within PARTIAL | Child microphone/FGS, Parent playback state, and live-audio UI were observed | No private audio was retained and no direct RTP progression evidence was available; a live label alone is insufficient |
| RA-03 — Android privacy-indicator visibility | Unproven within PARTIAL | Native microphone state and FGS notification were observed | OS indicator visibility was not independently proven |
| RA-04 — direct server terminal acknowledgement | Unavailable within PASS | Parent terminal UI and local native cleanup were observed | No authorized backend interface existed; local capture cleanup is proven independently of server receipt |
| RA-05 — exact full camera/service cleanup delay | Unproven within PASS | Microphone stop was estimated at 1.111 s and a later full native-clean state was observed | High-rate sampling did not begin immediately after Stop sharing; 546.340 s is only the delay to first independent full-clean observation |

## 4. Not-tested behavior outside the safe execution envelope

The following were not executed and must not be inferred from the completed cases:

| Behavior | Disposition | Reason / boundary |
|---|---|---|
| Force-stop behavior | NOT TESTED | Force-stop/process kill was prohibited; normal Recents removal is a different lifecycle event |
| Reboot and boot recovery | NOT TESTED at runtime; BG-05 BLOCKED | No approved reboot procedure; no reboot or boot simulation |
| Airplane mode, Wi-Fi/mobile-data interruption, data saver, router loss | NOT TESTED; BG-04-NI BLOCKED | No natural interruption occurred and settings changes were prohibited |
| Permission grant/revocation and one-time permission transitions | NOT TESTED | Existing permissions were preserved; revocation behavior is static inspection only |
| Realme autostart, battery optimization, background-protection, and Recents-lock setting changes | NOT TESTED | OEM settings were not changed; separate owner authorization would be required |
| Camera switch, rotate/full-screen controls, rear flashlight | NOT TESTED / NOT IMPLEMENTED by scoped source review | No corresponding current workflow was found; camera video was not reused as proof |
| Screen mirroring / MediaProjection | NOT IMPLEMENTED | RA-06 found no UI or source workflow; no system capture consent exists to test |
| Audio/video recording and recording-library retrieval | NOT TESTED / no recording workflow found | Recording private conversation or manufacturing media was prohibited; app-scoped filesystem scans were denied |
| Restrictive-network / carrier-NAT remote-media reliability | NOT TESTED | Live UI reported no configured TURN relay; no network changes were made |
| Historical BUG-002 installed-app snapshot validation | NOT RETESTED | Outside RA-01–RA-06; no installed-app upload or package-validation evidence was generated |
| Historical BUG-003 revoked-to-active same-process target lifecycle | NOT RETESTED | Current requests targeted a verified active/online Child; no revoked target was used |
| Full 104-requirement PDF parity | NOT TESTED by this focused follow-up | Only the mapped background/remote subset was executed; partial results cannot establish full parity |

## 5. Evidence-access and privacy limitations

- Backend access remained `UNAVAILABLE_NO_AUTHORIZED_INTERFACE`; no credentials or tokens were extracted to create access.
- App-scoped filesystem scans were permission-denied. Active capture was proven inactive, but absence of historical recording files was not independently established.
- No media bytes, notification contents, raw UI XML, private identifiers, raw coordinates, SSIDs, pairing material, or SDP/ICE/signaling payloads were retained.
- Results apply only to the recorded installed build, devices, accounts/sessions, and observed conditions. They do not generalize to force-stop, reboot, all Android/OEM devices, or every network/media condition.

## 6. Final disposition

The focused audit produced **2 PASS, 6 PARTIAL, 2 BLOCKED, and 1 NOT IMPLEMENTED** official results across 11 cases. No current case is FAIL and no official case is wholly NOT TESTED. The blocked and unproven sub-paths above prevent a full background-readiness or PDF-parity claim; no remediation was implemented.
