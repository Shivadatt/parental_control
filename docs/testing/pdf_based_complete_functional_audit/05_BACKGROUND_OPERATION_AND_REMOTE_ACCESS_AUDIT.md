# Background Operation and Remote Access Audit

**Audit dates:** 2026-11-26 through 2026-11-27  
**Parent:** `emulator-5554`, Android 17/API 37, HAVEN 1.0.0 (1)  
**Child:** `5HXWRGQ4IFU8WS4T`, RMX2161, Android 12/API 31, HAVEN 1.0.0 (1)  
**Overall result:** **PARTIAL.** Background heartbeat/location/service behavior and consented remote media were demonstrated, but immediate location/usage refresh semantics, exact screen-off upload proof, media-content/RTP proof and prompt Parent-End teardown remain incomplete.

## 1. Evidence standard

This audit keeps the following states separate:

- app foreground/background versus process existence;
- Guardian/Location/AudioAssistance service state versus actual camera/microphone capture;
- provider request/counter activity versus accepted server upload versus Parent receipt;
- request/consent/signalling/server status versus actual received media;
- Device Admin versus Device Owner enforcement;
- local capture release versus proven transmission stop.

Source presence, a service notification, an API record, an acknowledgement, ICE/DTLS state or a unit test was not accepted as standalone runtime proof.

## 2. Background telemetry and presence

| Scenario | Runtime observation | Result |
|---|---|---|
| Child UI in Launcher/background | GuardianService and LocationTrackingService remained active in the same process; Parent heartbeat advanced from `12:29` to `12:34` without manual Refresh | BG-01 PASS |
| Child screen off | Child remained asleep; Guardian/Location stayed foreground; Parent heartbeat advanced `12:55`→`13:00`; camera/recording/playback stayed inactive | BG-06 PARTIAL |
| Screen-off location | Network-location counters/history advanced, but no HAVEN-accepted upload and Parent receipt were proven inside the exact BG-06 window | Evidence gap retained |
| Normal Child relaunch | MainActivity focused, Guardian/Location active, Parent heartbeat advanced `13:15`→`13:20`; fresh accepted points later appeared through `13:37` | BG-07 PARTIAL |
| Secure keyguard | Visible UI remained behind the secure keyguard; no PIN/face-unlock bypass was attempted | Agent-controlled visible recovery blocked |
| Reboot/network interruption | Not authorized and not executed | Not tested |

Principal evidence: `evidence/lane2/BG01_summary.txt`, `BG06_child_monitor_summary.json`, `BG06_parent_summary.json`, `BG07_child_relaunch.txt`, `BG07_parent_summary.txt`, and `evidence/02_background_location_permissions_results.md`.

The monitor windows were serialized around a correlated boundary rather than fully simultaneous. Later Parent heartbeat advancement is independent evidence, not a claim that both devices were sampled at every instant.

## 3. Location freshness, refresh and history

- The initial `09:54` network fix was explicitly labelled **STALE LOCATION**, “not the child's current position,” with ±100.0 m accuracy.
- Parent Refresh left the stored `09:54`/`09:55` record unchanged. Child provider registrations existed at 60-second intervals, but sampled GPS/network counters did not advance during the immediate interval.
- After normal relaunch, Parent displayed a fresh `13:37` fix and accepted history points through `13:37`.
- The `13:37` uploads occurred after the BG-06 screen-off window and are not retroactive proof of an upload during that window.
- The 24-hour view rendered timestamped points in order with visible gaps.
- The 7-day view disclosed “most recent 500 points”; its visible span was approximately 23 hours because older points were capped.
- Location retention 30 days and usage retention 90 days were displayed separately from the route-view limit.

Statuses: LOC-01, LOC-02, LOC-04–LOC-07 and LOC-12 PASS; LOC-03, LOC-08 and LOC-11 PARTIAL; LOC-09/LOC-10 BLOCKED; LOC-13 NOT IMPLEMENTED.

Source trace: `lib/features/location/location_controller.dart:61-90` implements Refresh as `fetchLatestLocation(deviceId)` followed by history reload. It does not issue a Child new-fix command. This explains the observed reload semantics but does not establish the exact cause of the earlier delayed uploads.

## 4. Remote request targeting and delivery

### 4.1 Expected revoked-device rejection

Opening a revoked device and submitting its stale ID produced **“The device is not active.”** The backend requires an active device for a Parent. This is correct fail-closed authorization behavior, not a delivery failure for the online Child.

### 4.2 Active cold-start delivery

After a normal Parent process restart and direct selection of the verified active Child card:

1. Parent requested video or audio.
2. Parent entered the waiting state.
3. Child received the pending request while its main UI was backgrounded.
4. Child explicitly accepted.
5. Accept alone did not start capture.
6. Child explicitly tapped Join.
7. Native camera/microphone or recording state became active only after Join.
8. Parent joined automatically as receive-only.

Parent cancellation removed the Child pending request. The same-process revoked-to-active stale-target defect is BUG-003; it does not bypass server authorization.

Evidence: `evidence/lane4/L4_032_cold_parent_waiting.ui.txt`, `L4_032_cold_child_result.ui.txt`, `L4_032_parent_cancelled.ui.txt`, `L4_032_child_after_cancel.ui.txt`, and `03_remote_access_results.md`.

## 5. Camera media proof

The verified video run used `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`.

| Proof layer | Observation |
|---|---|
| Child raw UI | `Media connected Camera and microphone live…` |
| Parent raw UI | `Media connected Video live Ending stops video streaming.` |
| Parent-rendered frame 1 | mean luma 208.053; standard deviation 43.257; bright fraction 0.9867 |
| Parent-rendered frame 2 | mean luma 207.614; standard deviation 43.571; bright fraction 0.9857 |
| Parent-rendered frame 3 | mean luma 207.588; standard deviation 43.680; bright fraction 0.9849 |
| Adjacent mean-luma deltas | 0.473 and 0.230 |
| Aggregate | `all_frames_nonblack_varied: true`; Child capture active; Parent capture inactive |
| Retained media | none; metrics computed in memory and image bytes discarded |

This proves nonblack, varying Parent-rendered camera content rather than a static placeholder. It does not prove a deliberately staged scene change or provide direct numeric inbound RTP counters. The installed release does not expose the debug-only `DEBUG RTP` label.

The historical `all_parent_media_live: false` video value is a collector-matcher artifact: the actual combined accessibility label begins with `Media connected`, not `Video live`. Raw UI proves the live marker; historical summaries were not rewritten.

## 6. One-way audio proof

The verified audio run used `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json`.

- Child raw UI: `Media connected Microphone live…`.
- Parent `parent_media_connected`, `parent_live` and `parent_playback` were true.
- Parent camera and recording remained false.
- Child recording and AudioAssistanceService were active; Child camera remained false.
- Parent and Child native role state matched receive-only Parent / capturing Child.

No harmless spoken phrase and no direct inbound RTP counter were collected. Actual audible content delivery therefore remains **unproven**, not failed. AUD-02 and AUD-03 are PARTIAL.

## 7. Stop sharing and Parent End

| Path | Measured result | Status |
|---|---|---|
| Child Stop sharing — video | Native camera/recording clean in **1.759 s**; subsequent Parent End clean in 4.062 s because capture had already stopped | Works for tested video path |
| Parent End — video | Confirmation `16:38:25`; Child clean `16:39:18`; **52.624 s** | BUG-001 |
| Parent End — audio | Confirmation `16:42:53`; Child clean `16:43:44`; **51.051 s** | BUG-001 |
| Child Stop sharing — audio only | Not independently executed | AUD-05 NOT TESTED |

The Parent-End timestamps are confirmation taps, not directly logged server acknowledgement times. Evidence proves delayed **local capture release**, not continued transmission. Both runs eventually reached clean native state and terminal UI.

## 8. TURN and transport

Both media UIs displayed **“Relay not configured”** and the no-TURN warning. The ICE response contained STUN but no TURN relay. Media worked on the tested network; restrictive-network/carrier-NAT reliability was not tested.

This is **CONFIG-001**, a deployment/configuration gap, not automatically an application-code defect. Source behavior is consistent: `supabase/functions/_shared/turn.ts:84-92` returns `turn_configured: false` when TURN URL or secret is absent.

## 9. Screen mirroring and recording

- Parent Remote assistance exposed only Request audio and Request video.
- Runtime disclosure: **“Nothing is recorded, and no screenshots or screen capture are taken.”**
- Recent sessions had no record/save/manage controls.
- No HAVEN MediaProjection workflow was located.
- Camera video was not substituted for screen mirroring.

MIR-01–MIR-03, BG-05 and AUD-07 are NOT IMPLEMENTED.

## 10. Device Admin versus Device Owner

The Child has Device Admin enabled; Device Owner is unavailable and was not provisioned.

Parent displayed **“Enforcement: Device admin only”**, **“App suspension unsupported on this device”**, and **“A database flag does not block an app.”** Child Rules displayed **“Not enforceable on this phone”** and explicitly said configured rules were not claimed as applied.

No app blocking, quota blocking, bedtime enforcement or suspension success is claimed. Policy save/delivery and managed enforcement cases remain BLOCKED. The coexistence of “Enforced on device” wording in some status surfaces with the Device Owner warning is retained as a semantic concern, not promoted to a proven enforcement defect without a configured-rule run.

## 11. Final state

At `2026-11-27T09:23:26+05:30`–`09:26:01+05:30`:

- Child was at Launcher, screen awake.
- Child services were GuardianService and LocationTrackingService only.
- Child camera, recording and playback were inactive.
- Camera/microphone app-ops remained allowed; historical grants were not treated as active capture.
- Wi-Fi/mobile data were enabled, airplane mode/low power off, default network validated, and ping succeeded.
- No AudioAssistanceService or remote capture remained.
- The latest completed media run also ended with no open session and clean Parent/Child capture state.
- The Parent emulator subsequently shut down after disk-space pressure. Current Parent service/session state could not be re-verified, so FIN-01 is PARTIAL.

Final Child evidence: `evidence/lane2/FINAL_AUDIT_child.json`, `FINAL_AUDIT_child_network_settings.txt`, `FINAL_AUDIT_child_connectivity.txt`, and `FINAL_AUDIT_child_ping.txt`.

## 12. Conclusions

1. Background heartbeat, service survival and normal relaunch recovery are demonstrated within the sampled limits.
2. Location Refresh is a stored-data reload, not proven new-fix acquisition.
3. Consented camera delivery and audio live/playback state are demonstrated; full RTP/audio-content proof is absent.
4. Explicit Accept then Join and receive-only Parent behavior are positive privacy evidence.
5. Parent End has a confirmed High-severity delayed local capture-release defect.
6. Device Owner enforcement, screen mirroring and recording cannot be claimed.
7. No remediation was attempted.
