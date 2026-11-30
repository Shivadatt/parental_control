# Parent-Initiated Remote Access Runtime Results

**Audit date:** 2026-11-27  
**Lane:** RA-01 through RA-06  
**Evidence root:** `evidence/remote/`  
**Overall result:** **PARTIAL.** Current runtime proof was obtained for consent-gated camera video, one-way-audio live/playback state, Child Stop sharing, Parent End cleanup, and screen-mirroring absence. Automatic incoming-request delivery while the Child remained untouched was not proven, and actual audible audio content/inbound RTP was not proven. This is not a claim of full PDF parity.

## 1. Scope, provenance, and method

This report records the current follow-up run only. The 2026-11-26 remote-access audit is treated as historical evidence and a regression target, not as proof for this run.

| Role | Alias | Android / API | HAVEN app | Relevant baseline |
|---|---|---|---|---|
| Parent | P0 | Android 17 / API 37 | 1.0.0 (1), target SDK 36 | HAVEN foreground; no HAVEN foreground service; camera, microphone, and playback inactive |
| Child | C0 | Android 12 / API 31 | 1.0.0 (1), target SDK 36 | Launcher/background; Guardian and Location foreground services only; camera, microphone, and playback inactive |

- Backend access: `UNAVAILABLE_NO_AUTHORIZED_INTERFACE`. No direct backend, RPC, API, credential, or token access was used.
- UTC is the canonical timestamp source. Device clocks were compared read-only; no setting was changed.
- Every tap was preceded by inspection of the current UI and required one enabled, visible intended control. Before/after surfaces and UTC timestamps are retained in the run JSON.
- Existing pairing, permissions, accounts, session records, network settings, and device settings were preserved. No build, install, uninstall, data clear, factory reset, Device Owner action, force-stop, Git mutation, or source/config change was performed.
- Normal in-app requests and session records were created and ended through the real UI. No QA/session record was deleted.
- Parent was receive-only throughout. Child consent was performed only through the visible Accept and separate Join controls.
- No media bytes, notification contents, raw serials, account/family/device/session IDs, names, credentials, pairing material, coordinates, SSIDs, unrelated package identities, or SDP/ICE/signaling payloads were retained.

RA-05 was executed on the already-consented RA-02 video session before RA-03/RA-04. RA-04 used the separate RA-03 audio session. Cases are reported below in the required RA-01 through RA-06 order.

## 2. Status summary

| Case | Status | Current runtime basis |
|---|---|---|
| RA-01 | PARTIAL | Real video request created; 98.567 s untouched background observation showed no automatic HAVEN foreground transition or new incoming-request notification; pending request appeared only after manual reopen |
| RA-02 | PARTIAL | Explicit Accept then separate Join; Accept alone did not capture; nonblack changing Parent-rendered frames; Child camera/microphone/FGS active after Join; Parent capture inactive; required Android privacy-indicator visibility not proven |
| RA-03 | PARTIAL | Separate audio request, 86.515 s untouched background observation, explicit Accept/Join, Child microphone/FGS and Parent playback proven; actual audible content/inbound RTP unproven |
| RA-04 | PASS | Parent End on active audio session; first Child native-clean observation 5.709 s after confirmation; clean state held for three samples |
| RA-05 | PASS | Actual Child Stop sharing confirmation independently released local camera/microphone and AudioAssistanceService while the server session remained open |
| RA-06 | NOT IMPLEMENTED | Current Parent UI and 186-file source scan found no screen-mirroring/MediaProjection path; no consent attempted |

## 3. RA-01 — Parent Request video while Child is backgrounded

**Status: PARTIAL**

### Current runtime proof

1. From P0 Screen time, the audit navigated Back to the device list, verified the merged active/online Child identity label, and opened **Remote assistance**. No active or pending session was present.
2. C0 was placed on normal Home at `2026-11-27T08:27:24.103Z`.
3. P0 tapped **Request video** at `2026-11-27T08:27:42.565Z`, then **Send request** at `2026-11-27T08:27:52.967Z`.
4. C0 was not opened or touched during the no-open window:
   - Start: `2026-11-27T08:28:12.645Z`
   - End: `2026-11-27T08:29:51.212Z`
   - Duration: **98.567 s**, 16 samples
5. During that window C0 never became HAVEN foreground. No new HAVEN notification channel, camera capture, microphone capture, or AudioAssistanceService appeared. Existing Guardian/Location notifications remained metadata-only evidence.
6. The audit manually reopened HAVEN at `2026-11-27T08:35:05.481Z`. After normal navigation, the pending video request became visible at `2026-11-27T08:35:39.702Z`.
7. RA-01 did **not** Accept. The pending request was continued into RA-02.

### Interpretation and limitations

- The request was created through the normal Parent UI and was discoverable after manual Child reopening.
- No native incoming-request notification or automatic request UI appeared while C0 remained untouched. Current source-derived polling is approximately 20 s in the Child shell and 15 s on Requests while the controller/process remains alive; no push/FCM incoming-request path was found.
- No backend receipt timestamp was available. The result is therefore **PARTIAL**, not proof of automatic background delivery.
- Evidence: `RA-01_R1.json`.

## 4. RA-02 — Consented camera video and changing Parent frames

**Status: PARTIAL**

### Current runtime proof

1. The RA-01 pending request/native-clean snapshot was captured at `2026-11-27T08:36:20.623Z`: camera and microphone inactive; AudioAssistanceService absent; only Guardian/Location present.
2. C0 tapped **Accept** at `2026-11-27T08:36:52.993Z` and confirmed **Accept request** at `2026-11-27T08:37:20.305Z`.
3. After Accept but before Join, the `2026-11-27T08:37:49.395Z` native sample showed:
   - HAVEN camera closed;
   - microphone capture false;
   - AudioAssistanceService absent;
   - only Guardian/Location services.
4. C0 tapped **Join with camera and microphone** at `2026-11-27T08:38:01.365Z`, then the separate **Join now** confirmation at `2026-11-27T08:38:30.272Z`.
5. No Android permission prompt appeared. Existing camera/microphone grants were reused; those grants were not treated as per-session consent.
6. At `2026-11-27T08:39:12.257Z`, C0 native state showed HAVEN camera open on camera ID 1, microphone capture active, and AudioAssistanceService foreground with ID `4303` and channel `audio_assistance_channel`. Guardian/Location remained present.
7. P0 showed **Media connected / Video live**. P0 native camera and microphone remained inactive while playback was active.
8. A safe black/white checkerboard was staged on P0 while C0 camera capture remained active and P0 was non-HAVEN foreground. HAVEN was then reopened. Three final in-memory Parent video-region samples were nonblack and had distinct signatures:

| UTC | Mean luma | Stddev | Bright fraction | Signature SHA-256 |
|---|---:|---:|---:|---|
| `2026-11-27T08:49:06.101Z` | 196.882 | 44.937 | 0.9928 | `f27f47095169c72774229c441d91f641dfc695a7bdfa8bcd4a8b160531cf1e07` |
| `2026-11-27T08:50:07.822Z` | 199.237 | 43.758 | 0.9945 | `5664c88c189dbc7b910fe215ae84bff6182783369382e150cb5a02e5dc4fcfac` |
| `2026-11-27T08:50:11.824Z` | 199.388 | 43.697 | 0.9944 | `6e49be7207438e8df4f39c20b54732f865fca334122796f6cc1bd01e63ef0075` |

### Why PARTIAL

Changing Parent-rendered frames, explicit consent gating, Child native camera/microphone/FGS state, and Parent receive-only state were proven. The required Android privacy-indicator visibility was not proven, so an important RA-02 sub-path remains unproven under the brief's PARTIAL rule.

### Limitations

- No direct inbound RTP counters were available. Proof is based on actual changing, nonblack Parent-rendered frames plus native capture state, not server Active/ICE/service presence alone.
- The OEM privacy-indicator pixel area was unchanged/zero in the tested samples; Android indicator visibility on that skin is not proven. Native camera/microphone state and the audio FGS notification were proven.
- App-scoped filesystem scans were permission-denied. Runtime artifact absence is not independently claimed; UI/source show no recording workflow and the audit retained zero media bytes.
- The live UI displayed **Relay not configured / No TURN relay is configured**. Restrictive-network/carrier-NAT reliability was not tested.
- Evidence: `RA-02_R1.json`.

## 5. RA-03 — Separate one-way audio request

**Status: PARTIAL**

### Current runtime proof

1. Clean pre-request samples were captured on P0 at `2026-11-27T09:07:08.442Z` and C0 at `2026-11-27T09:07:29.738Z`.
2. P0 tapped **Request audio** at `2026-11-27T09:08:29.416Z`, then **Send request** at `2026-11-27T09:09:35.096Z`.
3. C0 was placed on normal Home at `2026-11-27T09:10:11.106Z` and left untouched until `2026-11-27T09:11:37.621Z`: **86.515 s**, 8 samples. No HAVEN foreground transition, camera, microphone, AudioAssistanceService, or new notification channel appeared.
4. The audit manually reopened HAVEN at `2026-11-27T09:11:47.852Z`. The pending audio request was visible in the pre-consent snapshot at `2026-11-27T09:15:50.885Z`.
5. C0 tapped **Accept** at `2026-11-27T09:15:58.986Z` and confirmed **Accept request** at `2026-11-27T09:16:21.220Z`.
6. At `2026-11-27T09:16:41.129Z`, after Accept but before Join, microphone capture was false and AudioAssistanceService was absent.
7. C0 tapped **Join with microphone** at `2026-11-27T09:16:58.147Z`, then **Join now** at `2026-11-27T09:17:21.008Z`. No new Android permission prompt appeared.
8. At `2026-11-27T09:18:07.674Z`, C0 native state showed microphone capture active, camera closed, and AudioAssistanceService foreground with ID `4303` and channel `audio_assistance_channel`.
9. At `2026-11-27T09:18:22.705Z`, P0 showed **One-way audio live / Media connected / Audio live**. Native Parent playback was active; Parent camera and microphone remained inactive; no Parent HAVEN service was present.
10. Cleanup was measured separately in RA-04.

### Why PARTIAL

Microphone capture, Child audio FGS, Parent playback state, and live-audio UI were proven. Actual audible content and inbound RTP counters were not available, and no private audio was retained. The result does not claim end-to-end audible-content proof. No TURN relay was configured, and app-scoped filesystem scans were denied.

Evidence: `RA-03_R1.json`.

## 6. RA-04 — Parent End cleanup timing

**Status: PASS**

### Current runtime proof

- Session source: the consented RA-03 one-way audio session.
- Pre-End state:
  - P0 at `2026-11-27T09:19:11.603Z`: playback active, camera/microphone inactive.
  - C0 at `2026-11-27T09:19:18.919Z`: microphone active, AudioAssistanceService foreground, camera closed.
- P0 tapped **End** at `2026-11-27T09:20:03.422Z` and confirmed **End session** at `2026-11-27T09:20:30.024Z`.
- Parent terminal UI was observed at `2026-11-27T09:20:33.591Z`.
- Parent native playback/camera/microphone were clean at `2026-11-27T09:20:35.426Z`: **5.402 s** after confirmation.
- The Child microphone stop event was timestamped at estimated canonical UTC `2026-11-27T09:20:32.757Z`: **2.733 s** after confirmation. This estimate converts the Asia/Kolkata device-local audio event and applies the baseline C0 clock offset.
- First full Child native-clean observation: `2026-11-27T09:20:35.733Z`, **5.709 s** after Parent confirmation. Camera, microphone, playback, and AudioAssistanceService were clean; only Guardian/Location services and their notification channels remained.
- The preceding dirty Child sample was before Parent confirmation, so the transition is bounded between confirmation and first clean observation: **0.000–5.709 s**. The 5.709 s value is the first-observed cleanup delay, not a claim of exact internal teardown timing.
- Nineteen samples were collected with a 1.0 s native/activity target. Full allowlisted UI surfaces were collected every five samples and on the clean streak; clean state held for three consecutive samples.
- Child terminal UI was observed at `2026-11-27T09:20:56.245Z`.

### Historical comparison and limitations

Historical BUG-001 measured approximately 51–52 s from Parent End confirmation to Child native clean. It was **not reproduced** in this run: current first Child native-clean observation was 5.709 s. One non-recurrence does not prove the historical defect resolved in all conditions.

No authorized backend interface was available, so server terminal receipt was not directly verified. Evidence: `RA-04_R1.json` and `RA-04_R1_SAMPLES.json`.

## 7. RA-05 — Actual Child Stop sharing

**Status: PASS**

### Current runtime proof

This case reused the already-consented RA-02 video session; no additional session was created.

1. The visible Child **Stop sharing** control was verified at `2026-11-27T08:51:35.933Z`.
2. C0 tapped **Stop sharing** at `2026-11-27T08:52:26.893Z`. The confirmation stated: **“This turns off your camera and microphone on this phone immediately. The session stays open until your guardian ends it.”**
3. C0 confirmed **Stop sharing** at `2026-11-27T08:52:59.401Z`.
4. P0 was sampled independently at `2026-11-27T08:53:13.970Z`. The server session remained open and showed **Connecting media / Video not live**; Parent playback was still active. This Parent state was not used as proof of Child cleanup.
5. A Child microphone stop event was timestamped at estimated canonical UTC `2026-11-27T08:53:00.512Z`: **1.111 s** after confirmation, using the same device-local/clock-offset method as RA-04.
6. The first independent full Child clean observation was `2026-11-27T09:02:05.741Z`: camera closed, microphone inactive, AudioAssistanceService absent, playback inactive, and only Guardian/Location services and notification channels present.
7. P0 later confirmed **End session** at `2026-11-27T09:04:22.817Z`. Parent native cleanup was observed at `2026-11-27T09:04:34.656Z`; C0 remained clean at `2026-11-27T09:04:43.082Z`.

### Limitations

High-rate post-Stop native sampling did not begin immediately. Therefore the exact full camera/microphone/service cleanup delay is not claimed; the 546.340 s value is only the delay to the first independent full-clean observation. The separate microphone event supports prompt microphone release. App-scoped filesystem scans were denied, no media bytes were retained, and direct server terminal receipt was unavailable.

Evidence: `RA-05_R1.json`.

## 8. RA-06 — Screen mirroring absence

**Status: NOT IMPLEMENTED**

- P0 Remote assistance at `2026-11-27T09:07:08.394Z` exposed only **Request audio** and **Request video**. Its disclosure stated that no screenshots or screen capture are taken.
- A current source scan at `2026-11-27T09:20:49.065Z` covered 186 files under `lib/**/*.dart` and `android/**/*.kt|xml`.
- Zero matches were found for `MediaProjection`, `createScreenCaptureIntent`, `getDisplayMedia`, `FOREGROUND_SERVICE_MEDIA_PROJECTION`, `VIRTUAL_DISPLAY`, and `media_projection`.
- No MediaProjection/system screen-capture consent was requested. Camera-video evidence was not reused as screen-mirroring proof.

Evidence: `RA-06_R1.json`.

## 9. Cross-case answers

### Background delivery

RA-01 and RA-03 each created a real request and observed C0 untouched in the background for more than 60 s. Neither run produced an automatic HAVEN foreground transition or a new incoming-request notification. Both pending requests were discoverable after manual reopening. Current evidence supports polling-based discovery, not automatic background presentation.

### Consent

For both video and audio, explicit **Accept** alone left native capture off. A separate visible **Join** action was required before camera/microphone activation. Existing Android grants were reused without treating them as session consent. Parent camera/microphone remained inactive in all native samples.

### Changing media

RA-02 produced three nonblack Parent-rendered video-region samples with distinct SHA-256 signatures after a safe staged scene. No image bytes were retained. RA-03 proved Child microphone capture, audio FGS, Parent playback state, and live-audio UI, but not actual audible content or inbound RTP.

### Prompt stop

Child Stop sharing independently produced local microphone stop at an estimated 1.111 s and a later full native-clean observation. Parent End on the active audio session produced first full Child native clean at 5.709 s. Historical BUG-001 was not reproduced in this run.

## 10. Final safety state

**Status: PASS**, recorded at `2026-11-27T09:23:36.782Z`.

- P0 Remote assistance at `2026-11-27T09:22:32.808Z` showed only Ended audio/video cards with **No media is open**; no active or pending card.
- C0 Requests at `2026-11-27T09:22:43.909Z` showed no pending request.
- Both devices were then left on normal Home and observed as non-HAVEN foreground.
- P0: camera inactive, microphone inactive, playback inactive, no HAVEN foreground service or notification.
- C0: camera inactive, microphone/active recording inactive, playback inactive, AudioAssistanceService absent; only GuardianService (`4101`, `guardian_status`) and LocationTrackingService (`4202`, `location_sharing`) remained.
- All final native diagnostic commands exited successfully. No force-stop or prohibited cleanup action was used.
- No open session is proven by the current in-app UI. Direct backend terminal receipt remains unavailable.
- Active recording is proven inactive. Absence of historical recording files is not independently proven because app-scoped filesystem scans were denied; the audit itself retained zero media bytes.

Evidence: `RA-FINAL_R1.json` and `FINAL_SAFETY_STATE.json`.
