# 04 — Service Lifecycle and Android Limitations

## Scope and evidence rule

This is **Agent 4's static source inspection** of the current `main` working tree. No ADB, device interaction, build, permission change, settings change, backend change, or runtime claim was made. Paths below are relative to `D:\parentcontrol_app`; line anchors refer to the inspected working tree.

This report distinguishes:

- **Source expectation:** what the current code is designed to do.
- **Runtime proof:** what a BG/RA case actually observes. None of the current BG/RA cases was executed in this pass.
- **Historical observation:** prior-audit evidence, useful only as a hypothesis or regression target, not as proof of the current build or device.

The current brief defines **BG-05 as reboot recovery** and **RA-06 as screen mirroring**. Older audit documents reuse some BG identifiers for different purposes; their labels are not automatically mapped to this follow-up.

## Executive source findings

1. `GuardianService` is a native `dataSync` foreground service that performs its own HTTPS polling, telemetry, and uploads; it does not require a visible Flutter screen. `LocationTrackingService` is an explicit Child-enabled `location` foreground service. `AudioAssistanceService` is an active-session-only `microphone` foreground service.
2. There is **no app-level WorkManager, AlarmManager, JobScheduler, FCM/messaging service, or incoming-request notification path** in the scoped manifest, native source, Dart source, or declared dependencies. Guardian uses its own scheduled executors. Supabase server maintenance is not an Android scheduler.
3. A remote-assistance request is **created over HTTPS and discovered by Child Flutter polling**: 20 seconds in the linked Child shell and 15 seconds in the live request-inbox controller. Realtime starts after a session controller is opened. This is not push delivery and cannot wake a stopped Child process.
4. Camera and one-way audio both require a visible Child **Accept**, followed by a separate visible **Join**. Runtime permissions are checked/requested at Join. A confirmed microphone foreground service is required before `getUserMedia` opens either audio or video. The Parent is receive-only.
5. Screen mirroring is **NOT IMPLEMENTED**: no MediaProjection API, capture intent/token flow, media-projection foreground-service declaration/permission, screen-capture route, or database session kind exists. Camera video is not a substitute.
6. Recents removal is intentionally nonterminal for an active audio session; force-stop, reboot, OEM clean, and process death are treated as terminal for local media. These are source/design expectations, not device proof.
7. Parent End has two Child-side observation paths: session Realtime while Dart is alive, and a native 15-second session-state watchdog while the microphone service runs. The native watchdog stops the service but does **not directly stop WebRTC tracks**; Dart event handling must release them. Exact capture-stop timing therefore remains a runtime question.

## 1. Service declarations and actual start paths

Manifest evidence: `android/app/src/main/AndroidManifest.xml:4-18,79-93,107-115`.

| Service | Declaration | Actual start path | Start/restart behavior |
|---|---|---|---|
| `GuardianService` | Not exported; `foregroundServiceType="dataSync"`; manifest lines 79-82. | Linked Child identity/configuration is established, then `ChildShellController._resumeBackgroundWork()` calls the native wrapper when sync is configured and notifications are granted (`lib/features/child/controllers/child_shell_controller.dart:570-666`). The visible Retry path requests notifications if needed and starts it (`:839-908`). `BootReceiver` may start it after boot/package replacement (`android/app/src/main/kotlin/com/parentcontrol/parent_control/BootReceiver.kt:18-51`). | `GuardianService.start()` returns true when `startForegroundService` accepted the request, not when foreground promotion is proven (`GuardianService.kt:57-71`). `onStartCommand` returns `START_STICKY` only with valid stored config (`:165-171`). The internal watchdog only re-arms the tick executor; it is not a process/service restart mechanism (`:299-358`). |
| `LocationTrackingService` | Not exported; `foregroundServiceType="location"`; manifest lines 84-87. | Child explicitly enables location sharing, grants precise location and notifications, then starts with a 60-second requested interval (`child_shell_controller.dart:910-985`). Enrollment resume also starts it at 60 seconds only when the local sharing preference is on (`:617-666`). No boot start exists. | The start Boolean means the start request was accepted (`LocationTrackingService.kt:41-50`). It returns `START_STICKY` only after updates register successfully (`:83-97`); failure stops it with `START_NOT_STICKY`. Requested interval is clamped to 15-3600 seconds (`:88-90`). |
| `AudioAssistanceService` | Not exported; `stopWithTask="false"`; `foregroundServiceType="microphone"`; manifest lines 89-93. | Only the Child remote-session Join path reaches it: preflight permissions/notifications, native start request, wait for native `audio_assistance_started`, then `getUserMedia` (`remote_session_controller.dart:1368-1493`). It is not started by Guardian, location, or boot code. | The native start gate requires microphone permission and, on API 33+, notification permission (`AudioAssistanceService.kt:248-315`). Actual `startForeground` success is checked before `isRunning` is set and before the start event (`:440-468,618-637`). It returns `START_NOT_STICKY`; there is no automatic session restart. A reopened app requires visible Reconnect/Join and a fresh live-capture check (`remote_session_controller.dart:2677-2748`). |

`MainActivity` caches one process-scoped `FlutterEngine`, so Activity destruction does not intentionally destroy its WebRTC peer/tracks (`android/app/src/main/kotlin/com/parentcontrol/parent_control/MainActivity.kt:11-24,78-107`). `RemoteSessionRegistry` is app-scoped and keeps the active session controller across route pops; pause/hide does not tear media down (`lib/features/remote_assistance/remote_session_registry.dart:8-52,66-127`). This design supports background media, but it does not prove OEM/process survival.

### Boot receiver

A `BootReceiver` is present, enabled, and not exported. It handles `BOOT_COMPLETED` and `MY_PACKAGE_REPLACED` (`AndroidManifest.xml:107-115`). It acts only when stored Guardian intent and sync config exist. It requires notification permission and starts **Guardian only** (`BootReceiver.kt:18-51`). It does not restore location sharing or an audio session.

On API 35+, the receiver explicitly refuses to start `dataSync` from boot and records an app-reopen requirement (`BootReceiver.kt:31-37`). On the brief's Android 12 target, source suggests Guardian boot recovery is eligible, subject to stored state, permissions, OS policy, and OEM behavior. **BG-05 remains BLOCKED in this static-only pass** because no separately approved reboot procedure was supplied or executed.

### WorkManager and other Android schedulers

Scoped searches across `android/app/src/main`, `lib`, the manifest, Gradle files, and `pubspec.yaml` found no app-level `WorkManager`, `AlarmManager`, `JobScheduler`, periodic-work plugin, or background-fetch scheduler. Guardian's 10-second loop, its 60-second watchdog, location callbacks, and audio watchdogs are ordinary in-process executors/handlers (`GuardianService.kt:36-45,153-162,306-358`; `AudioAssistanceService.kt:107-121,676-723`). They stop when their process/service stops.

The dependencies declare Supabase and Flutter WebRTC but no app-level FCM or workmanager package (`pubspec.yaml:30-47`). The manifest declares no messaging service or media-projection service (`AndroidManifest.xml:79-122`). A transitive library implementation is not an app delivery workflow.

The backend has guarded `pg_cron` source schedules for pending-session expiry and offline detection (`supabase/migrations/20260101000100_functions.sql:946-970`) and an authenticated maintenance Edge Function (`supabase/functions/cron/index.ts:31-125`). These are server-side mechanisms; source does not prove deployed scheduling, and neither wakes an Android app.

## 2. Foreground-service types and notification behavior

Notification wording/content is intentionally not reproduced.

| Service | Notification behavior from source | Important limitation |
|---|---|---|
| Guardian | Low-importance channel, ongoing, only-alert-once, low-priority notification, MainActivity content intent; existing notification is updated on error/clear (`GuardianService.kt:699-753`). Promoted with `FOREGROUND_SERVICE_TYPE_DATA_SYNC` on API 29+ (`:736-747`). | Notification permission is required at creation (`:148-152`). There is no source watchdog for notification permission revoked after startup. Android 15 `dataSync` timeout is handled by recording an error and stopping (`:191-209`). |
| Location | Low-importance ongoing notification, only-alert-once, low priority, MainActivity content intent (`LocationTrackingService.kt:206-253`). Promoted with `FOREGROUND_SERVICE_TYPE_LOCATION` on API 29+ (`:242-253`). | Start fails if precise location or notifications are missing (`:62-81`). There is no periodic permission watchdog in this service. |
| Audio | Low-importance ongoing notification, only-alert-once, low priority, call category, MainActivity content intent, and a session-scoped Stop action (`AudioAssistanceService.kt:555-611`). Promoted with `FOREGROUND_SERVICE_TYPE_MICROPHONE` on API 30+ (`:618-637`). | Start requires microphone and API 33+ notification permission (`:248-257`). The service does not own WebRTC capture; the notification's continued presence is not itself media proof. |

The audio notification Stop action is protected against stale/newer sessions by session ID and start ID (`AudioAssistanceService.kt:388-409,583-594`). It emits `child_stopped`; Dart must then release tracks.

## 3. Exact background intervals and heartbeat evidence

### Guardian and monitoring

| Mechanism | Exact source interval / behavior | Evidence |
|---|---|---|
| Native tick | Immediate, then fixed delay of 10 seconds | `GuardianService.kt:36-45,153-162` |
| Policy enforcement tick | Every 60 seconds | `GuardianService.kt:249-258` |
| Native command poll | Every 20 seconds when allowed | `GuardianService.kt:260-277` |
| Heartbeat | Every 5 minutes after a successful send | `GuardianService.kt:279-281` |
| Heartbeat failure | Next due time is set 60 seconds after failure; the 10-second tick controls actual firing granularity | `GuardianService.kt:279-281` |
| Installed-app upload | Every 30 minutes after success | `GuardianService.kt:282-284` |
| Usage upload | Every 60 minutes when entries are accepted | `GuardianService.kt:285-287` |
| Location upload | Each 10-second tick, only for a newer non-mock `LiveState` fix | `GuardianService.kt:288,592-625` |
| Location acquisition | Current Flutter start paths request 60 seconds; native clamp is 15-3600 seconds | `child_shell_controller.dart:648-650,959-961`; `LocationTrackingService.kt:35,88-90` |
| Guardian loop watchdog | Every 60 seconds; treats progress older than 3 × 10 seconds as stalled and re-arms the loop | `GuardianService.kt:306-358` |
| Parent dashboard/device list | Every 60 seconds while the controller is alive and connectivity reports online | `dashboard_controller.dart:19,63-76`; `devices_controller.dart:18,53-67` |
| Device detail | No periodic refresh in the controller; load/manual refresh | `device_detail_controller.dart:37-40,63-99` |

Heartbeat is a device-authenticated HTTPS `device-telemetry` call. It reports presence, charging/battery when available, enforcement mode, usage/location/background-location/camera/microphone/notification permission flags (`GuardianService.kt:499-528`). The server sets `last_seen_at` from server receipt time; the client's `online` Boolean is not trusted as presence (`supabase/functions/device-telemetry/index.ts:68-119`). A local timer, cached dashboard value, or queued row is therefore not heartbeat proof.

Native HTTPS calls use 15-second connect and 20-second read timeouts (`android/app/src/main/kotlin/com/parentcontrol/parent_control/DeviceHttpClient.kt:13-50`). Screen-off operation must be assessed against OS/network suspension; no Guardian wake lock or WorkManager fallback exists in source.

### Active audio session

| Mechanism | Exact interval / behavior | Evidence |
|---|---|---|
| Microphone permission watchdog | Every 5 seconds | `AudioAssistanceService.kt:107-109,342-357` |
| Dart permission/service probe | Every 2 seconds while Child capture is active | `remote_session_controller.dart:92-94,2106-2160` |
| Native parent-session-state watchdog | Fixed delay of 15 seconds while the service runs | `AudioAssistanceService.kt:109-121,694-723` |
| Capture-health watchdog | Every 15 seconds | `AudioAssistanceService.kt:365-384` |
| Dart capture heartbeat | Immediate and every 10 seconds | `remote_session_controller.dart:2241-2257` |
| Stale-capture threshold | 45 seconds without Dart confirmation | `AudioAssistanceService.kt:117,365-384` |
| Native start confirmation | Up to 5 seconds before Join fails closed | `remote_session_controller.dart:1414-1493` |
| Media statistics | Every 5 seconds | `remote_session_controller.dart:2268-2276` |

A 15-second `scheduleWithFixedDelay` is not a hard 15-second maximum detection time: the delay follows each completed HTTPS call, and transport/config errors are treated as unknown and keep the session running (`AudioAssistanceService.kt:714-719,735-763`).

## 4. Command and remote-request delivery

### Native Guardian commands: HTTP polling, not push

Parent commands are queued rows. The Edge Function clamps command TTL to 60-900 seconds, default 300 (`supabase/functions/device-command/handler.ts:176-190`). Guardian polls `device-command` with `action=poll` (`GuardianService.kt:360-372`). The SQL poll expires stale rows, atomically marks up to 20 pending commands delivered, increments attempts, and returns unexpired delivered commands (`supabase/migrations/20260101000100_functions.sql:596-649`).

Retry/backoff is native:

- successful poll restores 20 seconds;
- HTTP 401/403 multiplies the current delay by 6;
- HTTP 429 multiplies by 3;
- other failures multiply by 2;
- delay is capped at 300,000 ms (`GuardianService.kt:260-275`).

Commands are deduplicated locally and acknowledged after handling. A failed acknowledgement does not mark the command handled (`GuardianService.kt:374-392,465-497`). Supported native commands are `apply_policy`, `sync_policy`, `request_usage`, and `request_location`. `end_session` is explicitly rejected because live media is owned by the visible assistance workflow (`GuardianService.kt:400-464`).

Although migrations add `device_commands` to the Realtime publication (`20260101000100_functions.sql:906-944`), the inspected native Guardian delivery path is polling, not Realtime.

### Remote-assistance request discovery: Flutter polling, not FCM

1. Parent selects **Remote assistance → Request audio/video → Send request**. The repository invokes the `remote-session` Edge action `request` (`remote_assistance_page.dart:110-143,201-216`; `supabase_remote_session_repository.dart:29-46`).
2. The backend permits only `audio` or `video`, verifies the Parent and active device, and atomically creates a pending session (`supabase/functions/remote-session/index.ts:37,111-157`; `20261030000200_phase1_authorization.sql:221-308`).
3. A live linked Child shell polls pending pairing/session state every **20 seconds** (`child_shell_controller.dart:384-400,668-704`). The visible request-inbox controller independently polls every **15 seconds** while alive (`child_requests_controller.dart:25,42-51,73-105`).
4. The `pending_child` Edge action expires stale pending rows and returns at most 50 pending requests (`remote-session/index.ts:181-204`). Pending requests have a 10-minute deadline; accepting records consent and removes that deadline (`20261030000200_phase1_authorization.sql:277-299`; `remote-session/index.ts:232-263`).
5. Once a session controller is open, it fetches the row and subscribes to private Realtime Postgres changes for that session (`supabase_remote_session_repository.dart:195-206,323-398`). WebRTC offers/answers/ICE use `webrtc_signals` Realtime plus one replay of stored signals on subscribe (`:222-321`).

There is no FCM service, push token workflow, high-priority incoming-request notification, or native remote-request receiver in the inspected app. UI wording that a request is delivered/notifies the Child is not evidence of OS push. If the Child Dart isolate/controller is not alive or is suspended, source provides no native path to discover and display the request. **RA-01 must measure whether polling continues while backgrounded and whether any visible Child UI appears without reopening.**

Realtime is not a background wake-up mechanism. Session-channel errors are surfaced but not given an app-level retry loop (`remote_session_controller.dart:689-730`). Signaling-channel errors retry at 1/2/4/8/16 seconds; after five failed attempts it stops until refresh/user retry (`:846-905`). ICE recovery uses a 3-second disconnect grace, 2/5-second retry delays, and a 20-second cap per attempt; exhaustion stops local sharing but leaves the server session open (`:1919-2064`). Resume reconciliation rebuilds Parent receive-only media, but Child media only if capture was already live in the same process (`:2677-2748`).

### Server lifetime is not local capture proof

Only the requesting Parent can call the terminal `end` action; terminal end is idempotent (`remote-session/index.ts:308-350`). Accepted/active rows have no pending-request clock expiry (`20261028000200_parent_controlled_session_lifetime.sql:35-48`). However, an abandoned-session sweep can expire accepted/active rows older than 24 hours when invoked, and the maintenance Edge Function uses that threshold (`20261030000100_abandoned_session_sweep.sql:88-160`; `cron/index.ts:82-103`). Source alone does not prove that maintenance is deployed or invoked. Neither a server status nor a Realtime update proves that a camera/microphone track stopped.

## 5. Exact Child/Android approval steps

### Remote camera and one-way audio

Both use the same visible consent sequence; video differs only in camera acquisition:

1. **Parent:** open Remote assistance, choose Request video or Request audio, confirm Send request.
2. **Child request discovery:** request appears only through the running Child Flutter polling UI; there is no implemented push-notification Accept action.
3. **Per-session visible consent:** Child opens Assistance requests and confirms **Accept**. The backend records `consent_recorded` and a session nonce. Media remains off (`child_requests_page.dart:168-185`; `remote-session/index.ts:206-263`).
4. **Separate visible media action:** Child session page confirms **Join now**. Acceptance alone cannot start capture (`child_session_page.dart:632-662`; `remote_session_controller.dart:1080-1366`).
5. **One-time Android runtime permissions:** Child Join requests microphone always, camera only for video. Parent requests neither (`remote_session_controller.dart:1639-1657`). Existing grants are checked again before capture. A runtime grant is not a substitute for steps 3-4 or for future session consent.
6. **Notification requirement:** API 33+ notification permission is checked before microphone-service start. Denial fails Join with media off (`remote_session_controller.dart:1388-1398`).
7. **Native foreground-service confirmation:** the microphone service must actually enter foreground and emit confirmation before `getUserMedia`; timeout/start failure leaves media off (`:1414-1493`).
8. **Media acquisition:** audio opens microphone only. Video requests microphone plus front/user-facing camera, ideal 640×480 (`:1198-1234`). The Parent creates a receive-only offer and does not open capture (`:67-81,1283-1314`).
9. **Background continuation:** leaving the screen does not withdraw consent; the registry and process-scoped engine are designed to retain the authorized session. Actual Android/OEM behavior remains runtime-dependent.

The native microphone one-time probe cannot identify a temporary grant: Android exposes no public one-time flag, so native returns live `granted` but hardcodes `oneTime=false` (`NativeBridge.kt:303-318`; `device_admin_service.dart:168-178`). Consequently the displayed one-time warning is not a reliable detector. Live permission checks and visible user guidance remain necessary.

### Screen mirroring

**NOT IMPLEMENTED.** Scoped source searches found no `MediaProjection`, `MediaProjectionManager`, `createVirtualDisplay`, screen-capture result intent/token handling, `getDisplayMedia`, screen-mirroring route, or `FOREGROUND_SERVICE_MEDIA_PROJECTION` declaration/permission. The manifest has no media-projection service (`AndroidManifest.xml:79-122`), the session schema permits only audio/video (`20260101000000_core.sql:321-344`), and the Parent page exposes only audio/video requests and explicitly disclaims screen capture (`remote_assistance_page.dart:82-143`).

Therefore there are no exact Child/Android screen-mirroring approval steps to execute. A future genuine implementation would require its own visible Child action and Android MediaProjection system consent/token workflow plus the appropriate foreground-service declaration; none may be inferred from camera permission or camera video. **RA-06 = NOT IMPLEMENTED.**

## 6. Permission-revocation behavior — static inspection only

No permission was changed or revoked.

| Permission/state | Source behavior if absent or revoked | Static limitation |
|---|---|---|
| Microphone | Native audio permission watchdog checks every 5 seconds, clears service state, emits `permission_denied`, and shuts down (`AudioAssistanceService.kt:342-357`). Dart also checks every 2 seconds and, on confirmed loss, runs local media teardown and leaves the server session open (`remote_session_controller.dart:2106-2189`). | Native service shutdown does not directly call `track.stop`; Dart event delivery/teardown is required. Runtime order and latency are unproven. |
| Camera | Requested/checked before video Join; denial prevents `getUserMedia` (`remote_session_controller.dart:1371-1386,1647-1656`). | No camera-specific live permission poll or track-ended handler was found in the session controller. Camera-only revocation during an active video session is therefore a runtime gap; do not assume the UI text proves prompt track release. |
| Notifications | Required before Guardian/location creation and audio start (`GuardianService.kt:148-152`; `LocationTrackingService.kt:65-73`; `AudioAssistanceService.kt:440-447`). | No explicit running-service notification-revocation watcher was found. OS behavior after revocation must not be invented from source. |
| Precise/background location | Location start requires precise location and notifications. Background location is reported separately (`NativePermissions.kt:16-32`). The UI directs the Child to app settings for background location (`child_settings_tab.dart:144-159`). | The Dart permission wrapper accepts `backgroundLocation`, but native `requestPermissions` does not implement that flag (`device_admin_service.dart:210-226`; `NativeBridge.kt:455-497`). Location service has no periodic permission watchdog; provider/OS behavior after revocation needs runtime evidence. |
| Usage Access | Checked through AppOps; missing access prevents usage upload (`NativePermissions.kt:34-55`; `GuardianService.kt:558-563`). | A settings grant/revocation is not a runtime event handled by this service in inspected source. |
| One-time grants | Live grant is checked before Join; one-time flag is not publicly detectable (`NativeBridge.kt:303-318`). | Do not claim reliable one-time detection or automatic continuation after a temporary grant expires. |

Failed or unavailable bridge probes are treated as unknown, not as proof that a service stopped (`device_admin_service.dart:121-132`; `remote_session_controller.dart:2122-2157`). This fail-closed distinction must be preserved in runtime interpretation.

## 7. Recents removal, force-stop, reboot, and OEM restrictions

| Event | Static expectation | What it does not prove |
|---|---|---|
| Child app backgrounded | Native Guardian/location services are designed to continue independently of the visible Activity. An active audio session uses a microphone foreground service, partial wake lock, cached engine, and app-scoped registry (`AudioAssistanceService.kt:652-674`). | Doze, network suspension, OEM process management, actual heartbeat freshness, or media survival. |
| Task removed from Recents, **not force-stop** | Audio manifest explicitly sets `stopWithTask="false"`; `onTaskRemoved` emits nonterminal `audio_assistance_detached` and keeps service/session/wake lock/notification (`AudioAssistanceService.kt:488-507`). Guardian/location have no `onTaskRemoved` termination path in inspected source. | That the process survives on the target Realme build, that polling timers keep firing, or that media continues. BG-02 must prove this exact action; it is not force-stop evidence. |
| User/system force-stop | Audio source policy says local capture/service does not survive (`AudioAssistanceService.kt:45-61`). No implemented force-stop recovery receiver exists. `START_STICKY` is a request to the OS, not a guarantee against force-stop. | A later restart time, boot delivery, or OEM behavior. Do not conflate with Recents removal. |
| Reboot | BootReceiver may resume Guardian on OS versions where permitted and when stored intent/config/notifications remain. Location and audio have no boot-resume path. | Actual boot completion, persisted secure config, notification grant, or OEM autostart behavior. BG-05 is blocked without separate approval. |
| OEM task cleaner / memory kill | Audio source policy treats this as terminal for local capture. No app-level exemption or keep-alive scheduler bypass exists. | That a visible notification or wake lock prevents OEM cleanup. |

### Separate owner-authorized Realme verification required

Do not change these settings during this audit. A separate authorized Realme Android 12 check may need to record:

- battery optimization / unrestricted battery or power-saving exclusions;
- OEM autostart or secondary-launch/background-start allowlist;
- recent-app lock or OEM task-cleaner behavior;
- background mobile/Wi-Fi data and Data Saver restrictions;
- standby/sleep policy and any manufacturer-specific process limits;
- whether package replacement/reboot delivery is suppressed by OEM policy.

The app source does not detect or modify those OEM controls. Its Retry error only advises checking battery restrictions and notifications (`child_shell_controller.dart:890-902`). OEM restrictions must be reported as environmental dependencies, not silently treated as either PASS or application defect.

## 8. Parent End versus Child Stop sharing

### Child Stop sharing

Child **Stop sharing** confirms a local consent withdrawal, calls `withdrawConsent()`, stops timers/signaling, and invokes `_teardownMedia()`. It does **not** call server `end` (`remote_session_controller.dart:2191-2235`; `child_session_page.dart:664-684`). The Child home-card path also releases the registry/session controller (`child_shell_controller.dart:420-454`).

`_teardownMedia()` is serialized/idempotent. It closes/disposes the peer, stops/disposes local tracks, then stops the native microphone service if this controller confirmed it (`remote_session_controller.dart:2482-2561,2603-2617`). Native service-stop calls are session-scoped and bounded by 5-second timeouts (`:2570-2592`). The server row remains open until Parent End or an administrative/abandoned-session transition.

### Parent End

1. Parent confirms End; controller stops signaling/timers and tears down **Parent** local media first (`remote_session_controller.dart:2392-2457`).
2. It calls `remote-session/end`; only server confirmation permits terminal success UI. A failed server call preserves an error and does not pretend the session ended (`:2431-2456`; `remote_session_page.dart:241-274,571-601`).
3. Child can learn terminal state through:
   - the open session's Realtime subscription, which calls `_teardownMedia()` on terminal status (`remote_session_controller.dart:689-730,787-814`); or
   - the native microphone service's 15-second `session_state` HTTPS watchdog. A nonblank status outside requested/accepted/active is terminal; errors/blank status keep running (`AudioAssistanceService.kt:259-278,694-777`).
4. The native watchdog emits `session_ended_by_parent` and stops the foreground service. Dart handles that stop through its default failure branch and runs `_teardownMedia()` (`remote_session_controller.dart:576-653`).
5. Native service stop is **not** native WebRTC track stop. If the EventChannel sink/Dart controller is unavailable, native can prove service shutdown but not track release (`NativeEventBus.kt:8-26`).

### Unresolved timing hypotheses for RA-04

Measure each transition separately; do not collapse them into one “End latency”:

- Parent End tap → Parent peer close/dispose → Parent track/playback stop → server End acknowledgement/terminal row;
- server terminal row → Child Realtime receipt (if subscribed);
- alternatively, last successful native poll → terminal poll start → HTTP response → main-thread stop event;
- Child native service stop → Dart event handling → Child peer close/dispose → actual camera/microphone track stop;
- final Parent playback state and final Child notification/service state.

The current source contains awaits and bounded platform calls whose completion can vary. In particular, Child tracks stop after peer close/dispose, while the native watchdog itself only stops the service. Realtime failure, a suspended isolate, main-thread contention, network timeout, and a missing Dart sink can change the observed order. Source cannot select the dominant cause without RA-04 evidence.

### Historical observations only

The prior audit reported:

- Child Stop sharing in a video session: native camera/recording state clean in **1.759 s**; subsequent Parent End clean in **4.062 s** because capture had already stopped (`docs/testing/pdf_based_complete_functional_audit/03_remote_access_results.md:98-110`).
- Direct Parent End during active video/audio: native clean after **52.624 s** and **51.051 s**, respectively (`:112-121`).

Those are **historical measurements, not new proof**. The prior timestamps measured Parent confirmation tap to native clean state, not a directly logged server acknowledgement, and do not isolate Realtime, watchdog, or Dart teardown latency. They are regression targets only.

## 9. Background/live-media lifecycle matrix

| Feature | Background monitoring / live media | Required service | Command path | Child interaction | Android consent | Source-only conclusion | Runtime case ID | Static-pass status |
|---|---|---|---|---|---|---|---|---|
| Guardian telemetry/heartbeat | Background monitoring | Guardian `dataSync` FGS | Native HTTPS heartbeat every 5 min; command poll every 20 s with backoff | Initial linking/config; no per-poll action | Notifications for FGS; usage/location permissions affect related fields | Native work is independent of visible Flutter UI; actual screen-off/background freshness unproven | BG-01, BG-03 | NOT TESTED |
| Usage reporting | Background monitoring | Guardian; Android Usage Access | Native HTTPS upload every 60 min; on-demand command | Initial Usage Access grant/settings | Usage Access special access | Missing access prevents upload; queued/cached data must not be called fresh | BG-01, BG-03 | NOT TESTED |
| Location reporting | Background monitoring | Location `location` FGS + Guardian uploader | Provider callbacks requested at 60 s; Guardian uploads new fixes on 10 s ticks | Child enables local sharing; settings for background location | Precise location; separate background location; notifications | Explicitly gated and visible; actual background fixes/OEM survival unproven | BG-01, BG-02, BG-03 | NOT TESTED |
| Recents task removal | Background + possibly live media | Guardian/location; audio if active | Existing loops continue only if process/service survives | No new consent; audio emits nonterminal detach | No new prompt implemented | Audio is intentionally nonterminal; not force-stop proof | BG-02 | NOT TESTED |
| Parent dashboard/device status | Background monitoring display | No Child service beyond telemetry producer | Parent dashboard/list poll 60 s; device detail manual refresh | None | Existing Parent session | Auto-refresh depends on live controller/connectivity; stale-data behavior unproven | BG-04 | NOT TESTED |
| Reboot recovery | Background monitoring | BootReceiver → Guardian only | Boot/package-replacement broadcast | App reopen may be required on API 35+ | Stored intent/config and notifications | No location/audio restoration; target behavior still OS/OEM dependent | BG-05 | BLOCKED — no approved reboot in static pass |
| Incoming remote request | Live-media setup | No native incoming-request service | Parent HTTPS request; Child Flutter poll 20 s/15 s | Child must see request, then Accept and later Join | None to receive; no FCM path | No source proof of delivery without a live Child UI/isolate | RA-01 | NOT TESTED |
| Remote camera | Live media | Audio microphone FGS keeps process eligible; Flutter WebRTC owns camera track | Edge request/respond/start; Realtime session/signals; native parent-state watchdog | Visible Accept, visible Join; Stop sharing available | Camera + microphone runtime grants; API 33+ notifications; no MediaProjection | Front/user-facing camera path exists; no silent/always-on camera; background viability unproven | RA-02, RA-04 | NOT TESTED |
| One-way audio | Live media | Audio microphone FGS + partial wake lock; Flutter WebRTC owns mic track | Same request/consent/signaling path | Visible Accept, visible Join; notification/UI Stop | Microphone runtime grant; API 33+ notifications | Parent receive-only; actual audible RTP content and prompt teardown unproven | RA-03, RA-04, RA-05 | NOT TESTED |
| Parent End | Live-media teardown | Parent/Child Flutter peers; Child audio FGS | Parent Edge `end`; Child Realtime or native 15 s poll | Child action not required to observe End | No new grant | Server end is not local track-stop proof; timing must be decomposed | RA-04 | NOT TESTED |
| Child Stop sharing | Live-media teardown | Child Flutter peer/tracks; audio FGS | Local teardown only; server remains open | Visible Stop sharing confirmation | No new grant | Distinct from Parent End; no server termination | RA-05 | NOT TESTED |
| Screen mirroring | Live screen media | None implemented | None | None implemented | MediaProjection system consent/token flow absent | No MediaProjection workflow; camera video must not be substituted | RA-06 | NOT IMPLEMENTED |

## 10. Explicit limitations and claims that must wait for runtime evidence

The following cannot be concluded from this static pass:

- BG-01/BG-03: that heartbeat, usage, or location is fresh after backgrounding or screen-off, rather than cached or suspended.
- BG-02: that Recents removal preserves Guardian, location, audio, polling, and media on the target Realme build. Force-stop is a separate condition.
- BG-04: actual Parent refresh latency, offline/stale display behavior, and whether values are current.
- BG-05: actual reboot recovery. It remains blocked without separate approval; source only identifies the Guardian boot path and its API 35+ refusal.
- RA-01: whether a backgrounded Child receives/displays a request without reopening, and at what latency. No push path exists, so this must not be presumed.
- RA-02/RA-03: actual changing camera frames, audible one-way audio, Android privacy indicators, notification visibility, and continued media under target OEM policy. Server Active/ICE connected is not media proof.
- Permission revocation: exact camera/microphone/location/notification teardown behavior and timing. Revocation is prohibited in this audit.
- RA-04: server, Realtime, native-service, track-stop, and playback-stop delays individually. Prior 51-53 second observations are historical only.
- RA-05: separate runtime proof of Child Stop sharing and Parent-visible aftermath; it cannot be inferred from Parent End.
- Realme battery/autostart/background-data behavior: requires separate owner-authorized inspection and must not be changed here.
- Backend deployment/scheduling: migrations and Edge source describe intended behavior; they do not prove deployed cron/Realtime configuration.

No current-build PASS, PARTIAL, or FAIL is assigned by this report. Only the source-confirmed absence of screen mirroring is classified NOT IMPLEMENTED; reboot is BLOCKED by the static-only/no-approved-reboot scope; the other current BG/RA cases remain NOT TESTED pending their dedicated runtime evidence.
