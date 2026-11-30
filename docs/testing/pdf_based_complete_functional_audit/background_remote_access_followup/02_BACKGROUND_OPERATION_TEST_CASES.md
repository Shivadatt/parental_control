# 02 — Background Operation Test Cases

## 1. Authority and execution boundary

This document is Agent 1's executable plan for official cases **BG-01 through BG-05**. Agent 1 did not execute any case. At plan time every runtime field is **NOT TESTED**, except BG-05, which is **BLOCKED** by the supplied brief.

Execution is limited to the existing installed HAVEN app on the existing paired Parent and Child devices. Do not build or install another APK. Use the repository-pinned Flutter SDK only if a separate read-only SDK inspection is needed; it is not needed to perform the UI steps below.

### Fixed test inputs

| Alias | Existing device | Package | Use |
|---|---|---|---|
| P0 | Existing Parent emulator, existing Parent session | `com.parentcontrol.parent_control` | Parent UI and read-only backend evidence where safely available. |
| C0 | Existing Child Realme RMX2161, Android 12 | `com.parentcontrol.parent_control` | Child UI, normal background/Recents/power actions, native service evidence. |

Keep the serial number, account identifiers, display names, family IDs, device IDs, credentials and pairing material out of reports. Maintain any necessary alias-to-device lookup only in the executor's secure local notes, not in this document or `evidence/`.

### Absolute safety constraints

- No source, Dart, Kotlin, XML, manifest, Gradle, dependency, test, backend, Supabase, SQL schema/data, RLS, RPC, Edge Function, deployment, account or configuration changes.
- No logout, sign-out, unlink, recovery, re-pairing, account recreation, credential replacement, app-data/cache/secure-storage clearing, uninstall/reinstall, factory reset or Device Owner provisioning.
- No permission grant/revoke/reset; no battery optimization, autostart, OEM background, data-saver, Wi-Fi, airplane-mode or other device-setting changes.
- No force-stop, process kill, reboot, OEM task-cleaner invocation or destructive QA-data cleanup.
- No covert camera/microphone activation or recording. BG-01–BG-05 do not start a remote media session.
- No blind ADB taps or unverified UI automation. Verified UI automation may perform only the specified in-app or normal system-navigation actions after inspecting the current UI hierarchy/screenshot and uniquely identifying the visible control. It must never target account, pairing, permission, settings, policy-save or other prohibited controls. Read-only diagnostics must be verified and non-mutating.
- Do not use Child **Unlink**, **Sign out**, permission **Allow/Open settings**, policy **Save restrictions**, or **Start device recovery** controls.
- Preserve existing accounts, sessions, pairing, permissions, device state and residual QA data.
- Do not include credentials, tokens, auth headers, private display names, raw coordinates, SSIDs, unrelated package identities or notification contents in any artifact.
- If a required safe condition or approval is unavailable, classify the affected case/subcase **BLOCKED**. Never improvise a prohibited action.

## 2. Source-derived timing used by this plan

| Mechanism | Interval/threshold | Source anchor |
|---|---:|---|
| Guardian scheduler tick | 10 seconds | `android/app/src/main/kotlin/com/parentcontrol/parent_control/GuardianService.kt` |
| Guardian command poll | 20 seconds; failure backoff up to 5 minutes | `GuardianService.kt` |
| Guardian heartbeat | 5 minutes; failure retry after 60 seconds | `GuardianService.kt` |
| Guardian watchdog | 60 seconds; scheduler stall threshold 30 seconds | `GuardianService.kt` |
| Usage scheduled upload | 60 minutes | `GuardianService.kt` |
| Location service requested interval | 60 seconds default | `LocationTrackingService.kt` |
| Parent Dashboard / Devices polling | 60 seconds | `dashboard_controller.dart`, `devices_controller.dart` |
| Parent Device Detail / Location / Screen Time usage / Remote Assistance | Fetch-on-open/manual refresh | respective controllers |
| Child visible shell poll | 20 seconds while controller is alive | `child_shell_controller.dart` |
| Child Requests page poll | 15 seconds while controller is alive | `child_requests_controller.dart` |
| Parent presence chip | Healthy <12 min; stalled 12–30 min; offline ≥30 min/no heartbeat | `lib/data/models/device.dart` |
| Location stale display | `recorded_at` older than 10 minutes | `lib/data/models/telemetry.dart` |
| Usage stale display | `uploaded_at` older than 24 hours | `lib/data/models/telemetry.dart` |

The source has no per-heartbeat history table: `device-telemetry/heartbeat` updates `devices.last_seen_at`. Therefore exact heartbeat counting needs either sanitized server request evidence or time-series snapshots of `last_seen_at`; a single final value is insufficient.

## 3. Shared evidence contract

### 3.1 Required evidence bundle per executed case

Every executed case must have the following, using the case ID and a unique run ID in artifact names:

1. **Baseline manifest** — app versions, role aliases, Android version, existing permission capability values, Guardian/location/audio service state, current Parent presence chip, baseline `last_seen_at`, baseline latest location timestamps and baseline usage upload time. Do not capture private values listed in the safety constraints.
2. **Action timeline** — every tap/navigation/system action with UTC timestamp and device alias. Record the exact screen before and after each action.
3. **Parent UI evidence** — sanitized screenshots or screen recordings clipped to the relevant status/timestamp card. Record whether the value came from initial load, automatic polling, connectivity refresh or manual refresh.
4. **Child UI/native evidence** — pre-action Child state and post-window service-notification presence/absence by app/service/channel only. Never capture notification contents. If an approved read-only service diagnostic is available, retain component name, running state and start/stop time only.
5. **Backend evidence, where safely accessible** — sanitized read-only rows/logs for `devices`, `device_commands`, `usage_daily`, `location_events` and relevant audit/request records. Use parameterized `:device_id`, `:from`, `:to`; never paste real IDs into the report.
6. **Measurement worksheet** — all propagation/freshness calculations defined below, including clock source/offset and any unavailable measurement.
7. **Final disposition** — actual behavior, manual-opening requirement, Child approval requirement, Android system approval requirement, status and reason.

If backend evidence is inaccessible, do not fabricate it. Record the access limitation and use **PARTIAL** when an important propagation/freshness claim cannot be independently supported.

### 3.2 Sanitization rules

- Replace Parent/Child/family/device/session/command/event IDs with stable aliases such as `P0`, `C0`, `CMD-01`, `LOC-01`, `HB-01`.
- Replace private display names with role aliases. Crop or redact account headers, emails, QR/pairing codes and identifiers.
- Never capture raw latitude/longitude or an unredacted map. For location evidence retain only event alias, `recorded_at`, `received_at`, `accuracy_m`, `source` and stale/recent classification.
- For usage evidence retain only day, aggregate `total_ms`, `max(last_used_at)`, `max(uploaded_at)` and source. Do not capture per-app package names, app labels or unrelated app identities.
- For notification evidence retain only the HAVEN service notification's presence/absence and service type/channel. Do not capture title/body/text, sender, message preview or any other notification.
- Never capture request/response bodies containing device credentials, JWTs, publishable/secret keys, authorization headers, SDP, ICE candidates, signaling payloads or secure-storage values.
- Native logs must be filtered to timestamp, HAVEN component, service state, sanitized error category and watchdog/event reason. Exclude payloads and unrelated process logs.
- Store no raw artifact in either Markdown file. Executor artifacts belong only in the audit's `evidence/` folder under the separate execution authorization.

### 3.3 Time and propagation definitions

Record UTC timestamps in ISO-8601 with `Z`. Also record each device's local UTC offset and a known clock offset/difference when it can be observed without changing settings. If clock alignment is unknown, mark dependent delay measurements **unknown** and the affected claim **PARTIAL**.

Use these event names consistently:

- `t0`: the case's background/screen-off/Recents action timestamp.
- `t_parent_action`: Parent tap timestamp.
- `t_backend_create`: backend row/request creation timestamp.
- `t_command_delivered`: `device_commands.delivered_at`.
- `t_command_ack`: `device_commands.acked_at`.
- `t_server_receipt`: heartbeat `last_seen_at`, location `received_at`, or usage `uploaded_at` as applicable.
- `t_parent_fetch`: start/completion of the Parent read that obtained the value.
- `t_parent_render`: first observed display of that value on Parent.

Calculate separately:

- Command creation-to-delivery = `t_command_delivered - t_backend_create`.
- Delivery-to-ack = `t_command_ack - t_command_delivered`.
- Screen-off/background-to-receipt = `t_server_receipt - t0`.
- Server-to-Parent propagation = `t_parent_render - t_server_receipt`.
- Manual refresh propagation = `t_parent_render - t_refresh_tap`.
- Heartbeat interval = difference between consecutive **successful server heartbeat** times, not command polls or UI refreshes.

### 3.4 Freshness rules — mandatory for BG-03

Apply clock correction before comparison.

**Location**

- **Fresh acquisition during window:** `recorded_at >= t0` and `received_at >= t0`, with a new event alias not present in baseline.
- **Cached/delayed acquisition:** `recorded_at < t0` but `received_at >= t0`. This proves transport of an older fix, not a new screen-off fix.
- **Previously queued/stale:** both timestamps precede the window, or the event alias/timestamp matches baseline.
- A location service request or notification does not prove a new GPS/network fix.

**Usage**

- **Fresh upload during window:** `max(uploaded_at) > baseline_uploaded_at` is only an observation in this execution. Controlled correlation is BLOCKED because no `sync_policy` command is authorized; natural/scheduled upload remains uncorrelated without independent evidence.
- `last_used_at` and `total_ms` describe underlying UsageStats activity. A new `uploaded_at` can upload old activity; it does not prove new Child interaction during the window.
- If a changed upload time cannot be distinguished from a previously queued row or scheduled hourly upload, mark the controlled-upload claim **PARTIAL**.

**Heartbeat**

- A fresh heartbeat requires a server-confirmed `last_seen_at` later than the baseline after `t0`.
- A Parent chip change alone is not a heartbeat count.
- A watchdog re-arm, command poll, local `lastPollAt`, or notification refresh is not a successful server heartbeat.

### 3.5 Safe backend projection contract

Use only read-only access through an already authorized interface. No SQL writes or backend changes. Select the minimum fields needed:

| Record | Allowed sanitized projection |
|---|---|
| `devices` | alias, `last_seen_at`, `battery_level`, `is_charging`, `app_version`, `android_version`, permission capability booleans, `enforcement_mode`; exclude names, IDs, secrets and installation IDs. |
| `device_commands` | command alias, type, status, `created_at`, `expires_at`, `delivered_at`, `acked_at`, attempts and sanitized result counts/error category; exclude payload, IDs, idempotency key and actor IDs. |
| `usage_daily` | day, `sum(total_ms)`, `max(last_used_at)`, `max(uploaded_at)`, source; exclude package names/app labels/IDs. |
| `location_events` | event alias, `recorded_at`, `received_at`, `accuracy_m`, source; exclude lat/lng and IDs. |
| Audit/session/request records | event type, kind, status and event timestamps only; exclude identities and signaling/media payloads. |

### 3.6 Result classifications

- **PASS** — expected behavior directly verified at runtime with the required evidence.
- **PARTIAL** — some behavior verified, but an important sub-path, freshness distinction, timing measurement or evidence source remains unproven.
- **FAIL** — observed behavior directly contradicts the stated expected behavior. Record the contradiction; do not label it a code defect without review.
- **BLOCKED** — a required safe condition, approval or capability is unavailable.
- **NOT TESTED** — the case was not executed.
- **NOT IMPLEMENTED** — no corresponding product workflow exists. This is a source disposition, not a runtime pass/fail.

A case invalidated by Child reopening, force-stop, settings changes, lost pairing, unknown clock alignment or other prohibited intervention cannot be PASS. Record the invalidation and, if safe, start a new run ID rather than rewriting history.

## 4. Common preconditions and navigation

### 4.1 Preconditions for BG-01–BG-04

- P0 and C0 are the existing paired devices with active sessions and network availability.
- The installed app versions are recorded; no build/install/update is performed.
- Guardian is configured and running at baseline. If it is not running, the Child **Retry background protection** button may be used once as an existing safe app action, with timestamp and result recorded. If it cannot start without a prohibited permission/settings/configuration change, mark the case **BLOCKED**.
- Existing permission capability values are recorded. Missing permission is not repaired during these cases.
- No remote camera/audio session is active. If one is active, do not end it merely to make room; mark affected cases **BLOCKED** until the owner provides a safe state.
- C0 is initially unlocked with the Child app visible; P0 has the Parent app visible.
- Baseline backend values are captured before `t0`.
- No network interruption, reboot, force-stop, account action or device-setting change will be performed.

If a precondition fails, record it and stop rather than altering the device.

### 4.2 Exact Parent navigation

- Device status: **Dashboard → Open device**, or **Devices → Open device**.
- Usage: **Dashboard/Devices → Open device → Manage → Screen time**.
- Location: **Dashboard/Devices → Open device → Manage → Location**.
- Controlled sync for BG-03: **BLOCKED — prohibited in this execution.** The historical plan path `Dashboard/Devices → Open device → Manage → App restrictions → Request device sync` must not be used.
- Remote assistance is **not** opened for a media request in BG-01–BG-05.

### 4.3 Exact Child navigation for baseline only

- **Child app → This phone settings → Background protection** records Guardian state and last command check.
- **Child app → Home** records location-sharing state, pending-request summary and accepted/active-session card.
- Do not tap **Unlink this phone from the family**, **Sign out**, permission repair actions, or policy controls.

After `t0`, follow each case's no-reopen rule. Inspecting the notification shade is not opening the Child app, but capture only service notification presence/absence, never contents.

## 5. BG-01 — Child app sent to background

**PDF references:** p5 §9 background access; p6 §11 limitations and §14 reporting conditions. Mapping IDs: PS-03, PR-02, BK-01, BK-07, PM-08, PM-09, LM-03.

**Objective:** Determine whether configured background monitoring continues after normal Home navigation, without reopening the Child app, for at least two actual heartbeat/reporting intervals.

### Preconditions

- All common preconditions in §4.1.
- A baseline successful heartbeat time `H0` is available from backend evidence. If not, first observe and record a successful heartbeat `H1`, then measure two full subsequent intervals; extend the window as needed.
- Guardian notification is visible at baseline. Location notification is recorded only if location sharing is already enabled.
- P0 Dashboard is open and online.

### Exact Parent navigation

**Parent app → Dashboard → Open device** to capture initial presence, last seen, battery and reported permissions; return to **Dashboard** for the observation window. Do not use Device Detail's manual refresh as a substitute for automatic Dashboard polling.

### Exact Child navigation and initial state

1. **Child app → This phone settings → Background protection**; capture sanitized Running/Not running, service label and last command check.
2. **Child app → Home**; capture location-sharing state and confirm no accepted/active remote session.
3. Record C0 screen state, app version, permission capability values, Guardian/location notification presence and baseline `H0`/`last_seen_at`.
4. P0 records initial presence chip, last seen, battery and `t_baseline_parent_render`.

### Actions

1. At `t0`, press the normal Android **Home** action on C0. Record the visible destination (launcher/home), not an app switch to another HAVEN screen.
2. Do not reopen C0. Do not remove the task, force-stop, change settings, unlock into HAVEN or start media.
3. Keep P0 Dashboard visible. Observe for **at least 12 minutes**, which covers two five-minute heartbeat cycles plus margin. Extend if `H0` was not available or a cycle failed.
4. Capture sanitized `last_seen_at` snapshots at approximately `t0+1m`, `+3m`, `+5m`, `+7m`, `+10m` and `+12m`, or equivalent server request evidence. Capture P0 Dashboard state at the same checkpoints without manual refresh.
5. At the end, inspect C0's notification shade without opening HAVEN and record only Guardian/location service-notification presence or absence. Do not capture notification contents.

### Expected behavior

- With Guardian configured and Android/OEM permitting it, server-confirmed heartbeats continue after Home backgrounding.
- At least two actual five-minute reporting intervals are observed: `H2-H1 >= 5 minutes` and `H3-H2 >= 5 minutes`, or an equivalent sequence using confirmed baseline `H0`. Retry-sized gaps alone do not count as normal intervals.
- `last_seen_at` advances on the server; Dashboard/Devices polling should render the newer value within approximately one 60-second poll plus render/network time.
- The Guardian ongoing notification remains present while the service runs.
- No Child app opening, new approval or Parent command is required for heartbeat continuation.
- Android/OEM/battery/network restrictions may invalidate the expected continuation; if so, record the observed limitation and do not claim a permanent-survival guarantee.

### Required evidence

- **Parent:** initial and checkpoint Dashboard presence/last-seen/battery; record automatic versus manual refresh. Sanitized Device Detail baseline is allowed.
- **Child/native:** pre-background settings state; Home state; post-window service-notification presence/absence; approved read-only service diagnostic if available.
- **Backend:** baseline and time-series `devices.last_seen_at`, server heartbeat request/receipt evidence if available, permission/battery capability changes, and clock metadata.
- **Measurements:** each heartbeat interval, `t0` to each server receipt, server-to-Dashboard render delay, and first observed presence-chip transition if any.

### Manual opening / approval / system consent

- **Manual Child app opening required:** No during the case. If HAVEN is reopened, the run is invalid for this case.
- **Child approval required:** No for already enabled monitoring.
- **Android system approval required:** No new approval. Existing notification/FGS/background prerequisites must already be present; record them without changing anything.

### Status criteria

- **PASS:** two actual normal heartbeat intervals are proven after `t0`, server `last_seen_at` advances, P0 renders the update through the expected polling path, and native notification evidence supports the running service.
- **PARTIAL:** heartbeats continue but exact interval count, Parent render propagation or native service evidence is incomplete; or only one normal interval is proven.
- **FAIL:** direct evidence contradicts the expected continuation under the recorded baseline, such as configured Guardian stopping with no observed OS/OEM/network constraint. This is not automatically a code-defect conclusion.
- **BLOCKED:** Guardian cannot be safely started/verified, required backend/native evidence is unavailable, an active media session or other unsafe state prevents a clean run, or a prohibited action would be required.
- **NOT TESTED:** not executed.

**Actual behavior:** NOT TESTED — Agent 1 planning only.

## 6. BG-02 — Child app removed from Recents

**PDF references:** p5 §9 keep-alive/OEM cleanup; p6 §11 task-killer limitations. Mapping IDs: BK-05, BK-07, LM-01, LM-06.

**Objective:** Determine the actual Guardian/Location/telemetry outcome after a normal Recents task removal. Do not test or claim force-stop behavior.

### Preconditions

- All common preconditions in §4.1.
- C0 HAVEN is already in the background through normal Home navigation, not force-stopped.
- Guardian and, if enabled, location service are running at baseline with visible service notifications.
- No remote media session is active.
- Baseline heartbeat/location/usage timestamps and P0 presence are recorded.

### Exact Parent navigation

**Parent app → Dashboard → Open device** for baseline; return to **Dashboard** and keep it visible. Use manual refresh only at the final checkpoint and label it as manual.

### Exact Child navigation and initial state

1. From the launcher/home, record C0's current screen and Guardian/location notification presence.
2. Open Android **Recents** using the normal system navigation gesture/button.
3. Verify the HAVEN task card is present. If it is absent for an unknown reason, do not infer task removal; mark the case **BLOCKED/NOT TESTED** and investigate only through safe observation.

### Actions

1. At `t_remove`, swipe away **only the HAVEN task card** in Recents using the normal user gesture. A verified UI-automation swipe is permitted only after confirming the exact task card and Recents state; never use a blind coordinate swipe. Do not use **Clear all** if it would remove unrelated tasks, and do not use force-stop, settings or a task-cleaner app.
2. Record the post-removal Recents/launcher state. Do not reopen HAVEN.
3. Observe for **at least 12 minutes** to cover two heartbeat cycles. Capture P0 Dashboard checkpoints and backend `last_seen_at` time series as in BG-01.
4. Inspect C0 notification shade without opening HAVEN at baseline, after removal and at the end. Record only Guardian/location notification presence/absence. If an approved read-only service diagnostic exists, record component state/start/stop time only.
5. At the final checkpoint, P0 may open Device Detail and use the AppBar refresh/pull-to-refresh once; record the tap and resulting values separately from automatic polling.
6. Do not reopen C0 even at the end. If native service state cannot be established without reopening, record the evidence gap rather than invalidating the no-reopen condition.

### Expected behavior

- The independent source question is whether Guardian and Location survive normal task removal on this Realme Android 12 state. **Survival is not predetermined.**
- AudioAssistanceService's `stopWithTask="false"` and cached Flutter engine are source mechanisms, but no audio session is active and they do not prove Guardian/Location survival. Guardian/Location do not declare `stopWithTask="false"`.
- If services survive, heartbeats and applicable uploads should continue and FGS notifications should remain visible.
- If services stop, record the last successful heartbeat, service/notification disappearance time and Parent presence transition. A stopped result is a valid observed background limitation under the PDF's non-guarantee, not proof of force-stop behavior.
- Parent Offline may not appear immediately because the UI uses 12/30-minute heartbeat-age thresholds.

### Required evidence

- **Parent:** baseline/final Dashboard and Device Detail values, automatic versus manual refresh, last seen and presence-chip transition times.
- **Child/native:** exact normal Recents action, task card presence, service-notification presence/absence over time, approved read-only component state if available. No force-stop evidence is required or permitted.
- **Backend:** `last_seen_at` series, last successful heartbeat, any post-removal usage/location uploads, and sanitized command records if relevant.
- **Measurements:** `t_remove`, last pre-removal receipt, first post-removal receipt or first missed expected heartbeat, service disappearance time, server-to-Parent render delay and presence transition time.

### Manual opening / approval / system consent

- **Manual Child app opening required:** No. Reopening invalidates the run.
- **Child approval required:** No.
- **Android system approval required:** No new approval; only the normal Recents gesture is used.

### Status criteria

- **PASS:** normal task removal and no-reopen conditions are proven, and the combined Guardian/Location/telemetry outcome is unambiguous. Either continued service or stopped service can be a valid observed limitation; state which occurred.
- **PARTIAL:** task removal is proven, but one or more of Guardian state, Location state, notification state or telemetry outcome remains unproven.
- **FAIL:** evidence contradicts the recorded lifecycle facts, such as claiming service survival while the approved native evidence shows it stopped, or claiming force-stop behavior from a Recents test.
- **BLOCKED:** Recents/task card cannot be safely accessed, an active media session or other unsafe state exists, or a prohibited action would be required.
- **NOT TESTED:** not executed.

**Actual behavior:** NOT TESTED — Agent 1 planning only.

## 7. BG-03 — Screen-off operation

**PDF references:** p5 §9–§10 background access/permissions; p6 §11 stale-location limitations and §14 reporting conditions. Mapping IDs: PR-02, BK-08, BK-09, PM-01, PM-04, PM-09, LM-05.

**Objective:** Verify heartbeat, location and usage reporting while C0's screen is off, without unlocking/opening HAVEN during the observation window, and distinguish fresh acquisitions/uploads from cached or queued data.

### Preconditions

- All common preconditions in §4.1.
- Guardian and Location services are running; location sharing is already enabled on Child Home.
- Usage Access is already reported granted. If it is missing, do not grant it; usage subcase is **BLOCKED**.
- No policy or command precondition is required for this execution. Do not create/save a policy and do not tap **Request device sync**.
- Baseline latest location event alias/`recorded_at`/`received_at` and aggregate usage `max(uploaded_at)`/`max(last_used_at)` are recorded.
- No remote media session is active.

### Exact Parent navigation

1. **Parent app → Dashboard → Open device → Manage → Screen time**; record Usage Access state, last usage upload and Recent/Stale state.
2. Return to **Manage → Location**; record latest fix's `recorded_at`, `received_at`, accuracy/source and stale state without capturing the map/coordinates.
3. Return to **Manage → App restrictions** only to observe the existing page. Do not tap **Request device sync**, **Save restrictions**, or any command/policy control.

### Exact Child navigation and initial state

1. **Child app → Home**; record location-sharing state and no active session.
2. **Child app → This phone settings → Background protection**; record Guardian and permission capability state.
3. Record Guardian/location notification presence and baseline backend data.
4. At `t0`, put C0 to sleep using the normal power-button action. Record screen-off confirmation without opening HAVEN.

### Actions

1. Do not unlock or open C0 during the observation window. Do not change network, battery, location or OEM settings.
2. Keep P0 open for observation only. **Do not tap Request device sync**, create a command, call an RPC/API, save a policy, or trigger any backend/device action. The controlled usage-upload subcase is **BLOCKED** because that command action is not authorized.
3. Observe for **at least 12 minutes after `t0`** using existing services and naturally occurring processes only.
4. Capture authorized read-only heartbeat/location/usage evidence at checkpoints. Any naturally changed usage upload is classified as scheduled/uncorrelated unless independent command correlation already exists; no new command correlation may be manufactured.
5. Do not treat the scheduled 60-minute usage upload or `request_location` as a new fix. The implemented `request_location` uploads `LiveState.lastFix`; the located Parent sync button creates `sync_policy`, not `request_location`.
6. At the end of the window, unlock C0 only to inspect the notification shade for service presence/absence. Do not open HAVEN. Then use P0 Screen Time and Location manual refresh once each and record the refresh timestamps and values.
7. If post-window Child UI inspection is essential, it may occur only after the window and must be labeled post-observation; it cannot prove screen-off UI state.

### Expected behavior

- Guardian heartbeat continues under the same constraints as BG-01.
- Location service may request updates every 60 seconds, but a new server event is classified fresh only when `recorded_at >= t0`. A last-known fix seeded at service start or uploaded later with old `recorded_at` is cached/delayed data.
- Controlled `sync_policy` usage upload is **BLOCKED** in this execution because the required Parent command is not authorized. No command, policy save, RPC/API call or substitute trigger is permitted.
- A naturally observed new `uploaded_at` after `t0` may prove upload timing only if supported by authorized read-only evidence; it does not prove new foreground app activity during screen-off and is not a controlled-upload pass.
- The Parent Location and Screen Time usage pages do not periodically poll; values observed after the window require opening or manual refresh. Their stale state must follow `recorded_at`/`uploaded_at`, not `received_at` alone.
- If controlled upload cannot be distinguished from previously queued or scheduled data, the controlled-upload claim is **PARTIAL**.

### Required evidence

- **Parent:** pre/post Screen Time upload/stale state, Location timestamp/stale state, sync request UI and command confirmation, manual refresh timestamps. Exclude maps, coordinates and per-app lists.
- **Child/native:** pre-sleep service state, screen-off action, post-window service-notification presence/absence, approved read-only Guardian/Location/Usage reporter evidence if available. No unlock/open during window.
- **Backend:** heartbeat series; location event aliases with `recorded_at`/`received_at`; aggregate usage day/total/last-used/uploaded timestamps; `sync_policy` command lifecycle and sanitized result counts/error category.
- **Measurements:** screen-off-to-heartbeat, command create→deliver→ack, command-to-usage-upload, screen-off-to-location `recorded_at`, location acquisition→receipt, upload→manual Parent render, and fresh/cached classification for every candidate row.

### Freshness decision table

| Observed row | Required classification |
|---|---|
| New location event, `recorded_at >= t0`, `received_at >= t0` | Fresh acquisition during screen-off. |
| New location event, `recorded_at < t0`, `received_at >= t0` | Cached/delayed acquisition; fresh transport only. |
| Baseline location row reappears or both timestamps predate `t0` | Previously queued/stale; not fresh. |
| Aggregate usage `max(uploaded_at) > baseline`, correlated to the new `sync_policy` command | Fresh controlled upload; underlying activity may be old. |
| Usage upload time changes but command correlation is absent | Scheduled/uncorrelated upload; controlled-upload claim PARTIAL. |
| No new location or usage row | Record absence and reason; do not call cached data fresh. |

### Manual opening / approval / system consent

- **Manual Child app opening required:** No during the observation window. Any unlock/open invalidates the screen-off claim.
- **Child approval required:** No for already enabled monitoring.
- **Android system approval required:** No new approval. Existing Usage Access/location/notification/FGS prerequisites are recorded only.

### Status criteria

- **PASS:** not permitted in this execution because the mandatory controlled usage-upload subcase is BLOCKED.
- **PARTIAL:** safe screen-off subcases produce evidence, but controlled usage upload remains BLOCKED and/or location/heartbeat freshness, exact timing, or Parent/native/backend evidence is incomplete. A naturally changed upload remains scheduled/uncorrelated, not controlled.
- **FAIL:** direct evidence contradicts expected reporting under the recorded baseline, such as confirmed running/permitted services producing no required report without an explanatory OS/OEM/network constraint.
- **BLOCKED:** Usage Access/location/Guardian/safe sync preconditions are missing and cannot be corrected within scope, or the observation would require a prohibited action.
- **NOT TESTED:** not executed.

**Actual behavior:** NOT TESTED — Agent 1 planning only.

## 8. BG-04 — Parent dashboard while Child remains in background

**PDF references:** p2 §2 dashboard/reports; p6 §14 reporting/enforcement conditions. Mapping IDs: PS-03, PR-01, BK-10, BK-11.

**Objective:** Determine whether Parent values update automatically, by polling, or only after manual refresh while C0 remains out of the foreground.

### Preconditions

- All common preconditions in §4.1.
- C0 is already in the background through normal Home navigation and will remain untouched.
- P0 is online with Dashboard and Devices controllers alive.
- Baseline backend `last_seen_at`, battery/capabilities, latest location timestamps and usage upload time are recorded.
- No policy save is permitted to trigger the five-second acknowledgement poll.

### Exact Parent navigation

1. **Parent app → Dashboard**; record current device card and Updated timestamp.
2. **Parent app → Devices**; record the C0 list card.
3. **Devices → Open device**; record identity, last seen, battery, permissions and recent commands.
4. **Manage → Location**; record latest fix timestamps/stale state.
5. Back to **Manage → Screen time**; record Usage Access, last upload, Recent/Stale and aggregate usage only.
6. Return to Device Detail. Do not open Remote Assistance for a media request.

### Exact Child navigation and initial state

No Child navigation after `t0`. Before `t0`, use normal Home navigation and record the launcher/home screen. Keep C0 untouched for the entire case.

### Actions

1. At `t0`, record C0's background state and P0's current screen. Do not unlock into HAVEN.
2. **Automatic polling observation:** stay on **Devices** for at least **130 seconds** without manual refresh. Record the initial value and the first observed change, if any. Repeat on **Dashboard** for at least 130 seconds. Parent Dashboard/Devices source poll interval is 60 seconds.
3. **Fetch-on-open observation:** open **Device Detail** once and leave it untouched for at least 130 seconds. Record whether last seen/battery/permissions change without AppBar refresh or pull-to-refresh.
4. Open **Location** once and leave it untouched for at least 130 seconds. Record whether latest timestamps/stale state change automatically. Do not capture the map.
5. Open **Screen time** once and leave it untouched for at least 130 seconds. Record whether last upload/totals/stale state change automatically. Do not capture per-app identities.
6. At each page, perform one manual refresh using the AppBar refresh icon or pull-to-refresh. Record `t_refresh_tap`, fetch completion and first rendered new value.
7. Correlate each changed value with a backend receipt timestamp. A changed relative label alone is insufficient.
8. Do not toggle network, airplane mode, Wi-Fi or data saver. The network-interruption subcase below is separately **BLOCKED** under the supplied safety restrictions.

### Expected behavior

- **Dashboard and Devices:** automatic update means in-app 60-second polling, not Realtime. New `last_seen_at` should appear after a poll if the controller is alive, online and the backend row changed.
- **Device Detail:** fetch-on-open/manual only; no periodic timer or Realtime subscription was found. Values should remain at the loaded snapshot until AppBar/pull-to-refresh.
- **Location and Screen Time usage:** fetch-on-open/manual only; no periodic polling should change the loaded snapshot.
- **Remote Assistance:** fetch-on-open/manual for recent sessions; no request is made in this case.
- **Screen Time policy acknowledgement:** five-second polling exists only after saving a policy. BG-04 must not save a policy and must not attribute that timer to ordinary usage refresh.
- Stale location is based on `recorded_at` older than ten minutes; stale usage is based on `uploaded_at` older than 24 hours.
- Parent presence may lag actual service state because the chip uses 12/30-minute thresholds.

### Required evidence

- **Parent:** timestamped before/after screenshots for Dashboard, Devices, Device Detail, Location and Screen Time; initial-load versus polling versus manual-refresh labels; sanitized Updated/last-seen/upload/timestamp cards.
- **Child/native:** C0 remains backgrounded; service-notification presence/absence may be observed without opening HAVEN. Do not capture contents.
- **Backend:** `last_seen_at`, battery/capabilities, aggregate usage upload and location timestamp series over the case window.
- **Measurements:** backend receipt→Dashboard/Devices render; proof of no automatic detail/location/usage change over 130 seconds; manual-refresh tap→render; presence-chip transition if any.

### Manual opening / approval / system consent

- **Manual Child app opening required:** No. If HAVEN is opened, the case is invalid for the background condition.
- **Child approval required:** No.
- **Android system approval required:** No new approval.

### BG-04-NI — temporary network interruption subcase

**Status:** **BLOCKED** under the current brief. A safe temporary interruption would require changing network/device settings or using an uncontrolled external condition, both outside scope. Do not toggle airplane mode, Wi-Fi, mobile data, data saver or router settings. Record stale-data behavior only if a naturally occurring interruption is observed without intervention; otherwise retain BLOCKED. Do not claim offline/stale recovery from source inspection.

### Status criteria

- **BG-04 core PASS:** all five Parent surfaces are observed for the required no-touch windows, automatic 60-second Dashboard/Devices behavior is distinguished from fetch-on-open/manual detail/location/usage behavior, and backend correlation supports the result.
- **BG-04 core PARTIAL:** one or more surfaces or timing correlations are incomplete, but no prohibited action occurred.
- **BG-04 core FAIL:** observed update behavior directly contradicts the source-derived refresh expectation, such as Location updating periodically without a user fetch when no other mechanism is evidenced.
- **BG-04 core BLOCKED:** required safe baseline/evidence is unavailable.
- **BG-04-NI:** **BLOCKED** unless a safe natural interruption is observed; never PASS by changing settings.
- **Overall BG-04:** PASS only if core and NI are both proven; PARTIAL if core passes but NI remains BLOCKED; otherwise use the core status with the NI blocker stated explicitly.

**Actual behavior:** NOT TESTED — Agent 1 planning only. **BG-04-NI:** BLOCKED — no approved safe network-interruption procedure supplied.

## 9. BG-05 — Reboot recovery

**PDF references:** p5 §9 autostart; p6 §11–§12 background limitations/setup. Mapping IDs: BK-02, BK-07, LM-07.

**Objective:** Determine post-reboot Guardian recovery only under an already approved, non-destructive reboot procedure. None was supplied.

### Preconditions

Not met. The brief explicitly provides no approved safe reboot procedure and requires BG-05 to remain BLOCKED.

### Exact Parent navigation

Not executed. A future approved procedure would begin with **Parent app → Dashboard → Open device** for pre-reboot baseline only after separate authorization.

### Exact Child navigation and initial state

Not executed. Do not reboot C0 or P0. `BootReceiver.kt` statically handles `BOOT_COMPLETED`/`MY_PACKAGE_REPLACED` and conditionally restarts Guardian, but that is not runtime recovery proof. It does not restart Location or microphone services; Android 15+ dataSync boot start is explicitly refused in source.

### Actions

None. Do not improvise a reboot, power-cycle, app restart or boot simulation.

### Expected behavior

No runtime expectation is asserted. Static source indicates a conditional Guardian restart candidate when configured and notification permission exists, subject to Android version/OEM policy. Location/audio recovery is not implemented by the receiver.

### Required evidence

No runtime evidence. Retain this BLOCKED disposition and the source anchor. A future separately authorized reboot case must receive a new run/case record; do not overwrite this plan or infer success from `BootReceiver` presence.

### Manual opening / approval / system consent

- **Manual Child app opening required:** N/A.
- **Child approval required:** N/A.
- **Android system approval required:** Reboot authorization is absent.

### Status criteria

- **BLOCKED** — mandatory under the supplied brief.
- Any other status is invalid without a new explicit safe reboot authorization and procedure.

**Actual behavior:** BLOCKED — no approved safe reboot procedure supplied; no device was rebooted.

## 10. Execution stop rules

Stop the affected run immediately if any of the following occurs:

- HAVEN is reopened during a no-reopen/no-unlock window.
- A task is force-stopped, a process is killed, a device is rebooted, or an OEM cleaner is invoked.
- Any permission, account, pairing, device setting, network setting, app data or backend state is changed.
- An active remote media session is discovered or started.
- Private content, credentials, raw coordinates, SSIDs, package identities or notification contents enter an artifact.
- The installed app/device differs from the recorded baseline or cannot be safely identified.
- Required timing cannot be established and the executor is tempted to infer it from source or the historical audit.

Record the stop reason and use BLOCKED/PARTIAL/NOT TESTED as appropriate. Do not erase evidence or rewrite a failed/invalid run.

## 11. Agent 2 results-appending handoff

Agent 2 may append actual execution results **below the append marker in this same `02_BACKGROUND_OPERATION_TEST_CASES.md` file** while preserving every plan section above. Do not rewrite expected behavior, timing thresholds, safety rules or BG-05's BLOCKED disposition. Do not paste raw evidence into the Markdown; reference sanitized artifacts under `evidence/`.

For each executed run, append:

1. **Run header:** case ID, unique run ID, executor, execution date, P0/C0 aliases, installed app versions, Android version, start/end UTC and clock-offset notes.
2. **Precondition result:** each §4.1 item as met/not met/unknown, with baseline artifact references.
3. **Action timeline:** exact navigation/system actions and UTC timestamps, including `t0`, `t_parent_action`, refresh taps and final observation time.
4. **Actual behavior:** observed Parent state, Child background state, native service/notification state and backend records. Distinguish fact from inference.
5. **Evidence index:** artifact path, SHA-256, capture time, source surface, sanitization confirmation and related requirement IDs.
6. **Measurements:** heartbeat intervals; command create/deliver/ack; server receipt; Parent render; manual refresh; location fresh/cached classification; usage controlled/scheduled/queued classification.
7. **Required distinctions:** manual Child opening yes/no; Child approval yes/no; Android system approval yes/no; automatic update versus polling versus manual refresh; Recents versus force-stop; server state versus actual media/service state where relevant.
8. **Final status and reason:** one of PASS, PARTIAL, FAIL, BLOCKED, NOT TESTED or NOT IMPLEMENTED, with evidence references.
9. **Deviations/blockers:** any stop rule, unavailable evidence or unsafe precondition. Never convert a blocker into an inferred pass.

Suggested append row format:

`RUN_ID | CASE_ID | START_UTC | END_UTC | CHILD_OPENED_DURING_WINDOW | CHILD_APPROVAL | ANDROID_APPROVAL | HEARTBEAT_INTERVALS | PROPAGATION_MS | FRESHNESS_CLASS | STATUS | EVIDENCE_REFS | REASON`

The prior audit remains historical only. Agent 2 must not copy its conclusions into these runtime results.

---

## Authoritative runtime addendum — 2026-11-27 attachment

The authoritative Agent 2 instruction attachment narrows this execution as follows:

- Its document path resolves to this follow-up copy. New evidence stays under `evidence/background/`; the separate Agent 2 report is `11_AGENT_2_BACKGROUND_RUNTIME_RESULTS.md` in this follow-up folder. No prior-audit file is overwritten.
- **BG-03:** never tap **Request device sync**, create a command, save/modify a policy, invoke an RPC/API, or substitute another trigger. Controlled usage upload is **BLOCKED**. Overall BG-03 is **PARTIAL** if other safe subcases produce evidence; otherwise BLOCKED/NOT TESTED with the exact reason.
- Report **execution status** separately from **product outcome**. Execution values are TEST COMPLETED, PARTIALLY COMPLETED, BLOCKED, or NOT TESTED. Product-outcome values are VERIFIED, NOT VERIFIED, or INCONCLUSIVE, with Guardian and Location separated for BG-02.
- BG-01 separately reports heartbeat, Guardian continuity and Parent Dashboard propagation. BG-04 reports core and BG-04-NI separately. BG-05 remains BLOCKED.
- No backend interface is authorized in this environment. Parent UI timestamps are UI observations, not substitutes for backend receipt evidence; unsupported receipt/freshness claims remain unverified.

## APPEND-ONLY RUNTIME RESULTS — AGENT 2

No runtime results appended by Agent 1. BG-01–BG-04 remain NOT TESTED; BG-05 and BG-04-NI remain BLOCKED as specified above.

---

### Executed runtime results — 2026-11-27

Agent 2's runtime lane was stopped when the authoritative attachment narrowed the scope. The main agent continued that same lane; this is not an additional subagent. All results below are new runtime observations, not copied historical conclusions.

#### Common execution provenance

| Field | Value |
|---|---|
| Package / installed version | `com.parentcontrol.parent_control` / `1.0.0`, version code `1`, target SDK `36` |
| P0 | Existing Parent emulator, Android 17/API 37; UI UTC+05:30 |
| C0 | Existing Child Realme RMX2161, Android 12/API 31; UI UTC+05:30 |
| Repository baseline | Branch `main`, HEAD `03a2f7084bd09b131b5d91d1c64fcb94e45eac6b` |
| Baseline artifact | `evidence/00_baseline.json`; SHA-256 `b5e6ad7a07dafc7b5a5b6d51db56c04160fd6dd5c1e72a4bba5c2855420ab948` |
| C0 baseline services | Guardian foreground ID `4101`; Location foreground ID `4202`; Audio Assistance absent |
| Existing permissions | Fine/background/coarse location, camera and microphone granted; Usage Access allowed |
| Backend access | `UNAVAILABLE_NO_AUTHORIZED_INTERFACE`; no credentials or tokens were extracted |
| Clock alignment | Host/device UTC offset was 0 seconds in BG-01/BG-03/BG-04 evidence; BG-02 precondition showed a 1-second offset |
| Prohibited mutations | None: no build/install, source/config/Git/backend/account/pairing/permission/device-setting change, force-stop, reboot, data clear or uninstall |
| Evidence sanitation | JSON/JSONL privacy scan PASS; 159 background artifacts indexed in `evidence/background/EVIDENCE_MANIFEST_SHA256.json` |

The full manifest records each artifact's SHA-256, capture-time field/source, surface, related case and requirement IDs. A null capture time means a derived analyzer has no independent capture timestamp; it is not a raw observation.

#### Disposition summary

| Case | Execution status | Product outcome | Official status | Reason |
|---|---|---|---|---|
| BG-01 | TEST COMPLETED | INCONCLUSIVE | PARTIAL | Guardian and Location continuity verified; successful heartbeat receipt and exact server-to-Parent timing unproven. |
| BG-02 | BLOCKED | BACKGROUND SURVIVAL INCONCLUSIVE | BLOCKED | Two verified swipes did not remove the HAVEN Recents card; no post-removal window was started. |
| BG-03 | PARTIALLY COMPLETED | INCONCLUSIVE | PARTIAL | Screen-off service continuity and post-`t0` location display verified; controlled usage upload blocked, natural upload/heartbeat receipt unproven. |
| BG-04 core | TEST COMPLETED | VERIFIED | PARTIAL | All five Parent surfaces observed; refresh behavior verified, but backend receipt correlation is unavailable. |
| BG-04-NI | BLOCKED | INCONCLUSIVE | BLOCKED | No natural network interruption occurred; settings/network intervention prohibited. |
| BG-05 | BLOCKED | INCONCLUSIVE | BLOCKED | No authorized reboot/boot-simulation procedure; no reboot performed. |
| BG-04 overall | TEST COMPLETED for core; BLOCKED for NI | VERIFIED for core refresh behavior | PARTIAL | Core evidence is incomplete for backend correlation and NI remains blocked. |

`VERIFIED` for BG-04 refers only to the observed Parent refresh behavior. It does not mean backend delivery, heartbeat receipt or full PDF parity was verified.

### BG-01_R1 — Child app sent to background

- **Window:** `t0 = 2026-11-27T05:28:31Z`; observation `05:29:11Z–05:42:11Z`; 780 seconds; 13 checkpoints.
- **Preconditions:** paired devices, installed versions, network, Guardian/Location foreground services and no Audio Assistance service were recorded. A backend baseline heartbeat `H0` was unavailable, so the two-successful-heartbeat measurement could not be completed.
- **Action:** one verified normal `KEYCODE_HOME` on C0. P0 Dashboard remained open. C0 was not reopened, unlocked into HAVEN, force-stopped or otherwise intervened.
- **Child state:** launcher/Recents at all 13 checkpoints; zero HAVEN foreground observations; network validated at all 13; package-scoped notification presence at all 13. Notification contents were not retained.
- **Native continuity:** Guardian present/foreground 13/13; Location present/foreground 13/13; Audio Assistance absent 13/13.
- **Parent observation:** Dashboard advanced through absolute last-seen values `Nov 27, 2026 10:56 AM`, `11:01 AM`, `11:06 AM`. This proves automatic Parent UI change without a manual refresh, not the server receipt time or exact propagation delay.
- **Measurements:** successful server heartbeat intervals unknown; command create/deliver/ack not applicable; backend receipt→Parent render unknown; heartbeat receipt `false`.
- **Approvals:** manual Child opening during window: no; Child approval: no; new Android system approval: no.
- **Final:** execution TEST COMPLETED; Guardian continuity VERIFIED; Location continuity VERIFIED; heartbeat and overall product outcome INCONCLUSIVE; official PARTIAL.

| Evidence | SHA-256 |
|---|---|
| `evidence/background/BG-01_R1/01_before.json` | `117e820250eecfc5aeacc9e79c811d42d88af214599c3591e641cb69964392c0` |
| `evidence/background/BG-01_R1/04_action_timeline.json` | `062c9b17adacad508ded1a03a4b51b5702740c9b94cb482268e4e1d88be4ee47` |
| `evidence/background/BG-01_R1/05_checkpoints.jsonl` | `980495b1d37584d6bfd4986ad8600bc485f9e98a66bb7870eeb7fc2421ef63f0` |
| `evidence/background/BG-01_R1/06_completion.json` | `9cbf995b7f44e9a3a0a1b0a869c98289ae6e0dd99b307e81b22b0d34afac10e0` |
| `evidence/background/BG-01_R1/07_analysis.json` | `bf647651d81046774623b023605915cb56c7c24f73fc7679ae0150ed4a426e26` |

### BG-02_R1 — Child app removed from Recents

- **Window:** precondition recovery began `2026-11-27T05:47:35Z`; case stopped `05:53:20Z`. No 12-minute post-removal observation was started.
- **Precondition deviation:** initial Recents probes found no HAVEN task. BG-02 was not started at that point. Between cases, HAVEN was opened normally through its existing activity at `05:47:42Z` and returned Home at `05:47:50Z`; this recreated the approved precondition without changing settings or process state.
- **Verified target:** exactly one task-card-like HAVEN candidate was present in Recents after recovery.
- **Attempt 1:** verified rightward swipe at `05:49:17Z`; the card remained. Evidence: `03b_removal_not_verified.json`.
- **Attempt 2:** verified longer leftward swipe at `05:53:14Z`; the card remained. Evidence: `03b_after_left_swipe.json` and `03c_removal_not_verified.json`.
- **Stop:** no force-stop, Clear all, OEM cleaner, settings change or third improvised gesture. Actual task removal was not established.
- **Measurements:** Guardian/Location survival after actual removal NOT TESTED; heartbeat/telemetry after removal NOT TESTED; no post-removal propagation measurement exists.
- **Approvals:** manual opening before the case: yes, solely to restore the precondition; opening during the swipe sequence: no; Child approval: no; Android approval: no.
- **Final:** execution BLOCKED; product outcome BACKGROUND SURVIVAL INCONCLUSIVE; Guardian and Location post-removal outcomes NOT TESTED; official BLOCKED. Execution of a swipe is not a product pass.

| Evidence | SHA-256 |
|---|---|
| `evidence/background/BG-02_R1/00_precondition_open.json` | `ba9ac69eb539fac50abeb8e680dd182bad0cc22b19523460210c96a6d1988ed6` |
| `evidence/background/BG-02_R1/01d_recents_probe_after_precondition.json` | `29425065c87bbf7b3aab8d3c03150ee2deab40b38135ba8f13fcd031bea40323` |
| `evidence/background/BG-02_R1/04_action_timeline.json` | `e463a5fc5ff9c5928f22e5e0da2e710a5f5292df5550f7d97e3ec3f1fe45f8ac` |
| `evidence/background/BG-02_R1/04b_action_timeline.json` | `3852773e9c16b2eac9dc8848350921d8db8037ea82ed77bbcd5befe6d039841d` |
| `evidence/background/BG-02_R1/03_stop.json` | `385325d46698592dcda861867f77f7024bb0b14db64df71de3eac76b6406bcda` |

### BG-03_R1 — Screen-off operation

- **Window:** screen-off `t0 = 2026-11-27T06:26:05Z` (`11:56:05+05:30`); observation `06:26:20Z–06:38:20Z`; 720 seconds; 12 checkpoints.
- **Child state:** screen asleep at all 12 checkpoints; zero Child HAVEN foreground observations; package-scoped notification presence 12/12.
- **Native continuity:** Guardian present/foreground 12/12; Location present/foreground 12/12; Audio Assistance absent 12/12.
- **Heartbeat:** Parent Dashboard absolute last-seen values advanced to `Nov 27, 2026 11:57 AM` and `12:02 PM`; backend receipt remains unproven, so heartbeat outcome is INCONCLUSIVE.
- **Location before manual refresh:** captured `06:52:33Z`; recorded/received `Nov 27, 2026 12:20 PM` (`06:50:00Z`), GPS, `±8.1 m`, Recent.
- **Location after one manual refresh at `06:52:50Z`:** captured `06:53:03Z`; recorded `12:21 PM` (`06:51:00Z`), received `12:22 PM` (`06:52:00Z`), GPS, `±8.2 m`, Recent.
- **Freshness limitation:** these fixes are fresh relative to `t0`, but were displayed after the 12-minute observation ended. They do not prove a fix inside `06:26:20Z–06:38:20Z` or independently prove C0's screen state at the later capture. No executor Child opening occurred.
- **Usage:** before refresh, upload display `Nov 27, 2026 11:18 AM · 58 min ago` (`05:48:00Z`), before `t0`. One manual refresh at `06:49:05Z` changed Today `7h 50m → 8h 32m` and Last 7 days `73h 59m → 75h 20m`; an after-refresh upload timestamp was not visible. No natural post-`t0` upload was proven.
- **Controlled usage upload:** BLOCKED. `Request device sync` was never tapped; no command, policy save, RPC/API or backend/device trigger was created.
- **Approvals:** manual Child opening during observation: no; Child approval: no; new Android system approval: no.
- **Final:** execution PARTIALLY COMPLETED; Guardian/Location in-window continuity VERIFIED; post-`t0` fresh location display VERIFIED with scope limitation; heartbeat INCONCLUSIVE; usage upload NOT VERIFIED; overall product outcome INCONCLUSIVE; official PARTIAL, never PASS.

| Evidence | SHA-256 |
|---|---|
| `evidence/background/BG-03_R1/01_before_screen_off.json` | `c3eb6d9ddeac6018692b72e06677ff2739185c74d47e058f2f80fdb2a27b55d7` |
| `evidence/background/BG-03_R1/04_action_timeline.json` | `c776afbfc7364a45b200fb852d47dd8530d4d187893dc5259c85cac7ed637bc1` |
| `evidence/background/BG-03_R1/05_checkpoints.jsonl` | `f2e5ad5e543f6ff48182922e6f02d52642e8cd9f37fe35e171ea1b167d6f87b3` |
| `evidence/background/BG-03_R1/06_completion.json` | `dee9bd294ec098e0d716aef7dcd71b0398c55ac8bdf4960503ea3be056b3cc90` |
| `evidence/background/BG-03_R1/07_analysis.json` | `d5dda20f24b732ff1fb0f1c89669dd9a7905445b9ef042e8b97c01d1f8b7c303` |
| `evidence/background/BG-03_R1/04b_parent_refresh_timeline.json` | `1d0ba8ed905b8c9d411ee8bd53162c95da55d1a3e56fc7b9afc739a9b3402839` |
| `evidence/background/BG-03_R1/11_bg03_measurements.json` | `ede213e2096cf5913480f9d3797f3fa5c2b26b56cbb97fa726694bc1d672c540` |

### BG-04 — Parent refresh behavior while C0 remains backgrounded

C0 was not opened or unlocked by the executor during these windows. BG-04 snapshots show C0 awake on the launcher/Recents, with Guardian and Location foreground and Audio Assistance absent. C0 had been screen-off during BG-03 but was awake by BG-04; this out-of-band state change is not concealed or treated as continuous screen-off evidence.

| Surface / run | No-touch UTC window | Checkpoints / Parent touches | No-touch result | One manual refresh |
|---|---|---:|---|---|
| Dashboard / `BG-04_R1_DASHBOARD` | `06:57:09Z–06:59:51Z` | 5 / 0 | Absolute last seen advanced `12:22 PM → 12:27 PM` | `07:01:13Z`; displayed last seen remained `12:27 PM` |
| Devices / `BG-04_R1_DEVICES` | `07:02:23Z–07:05:05Z` | 5 / 0 | Absolute last seen advanced `12:27 PM → 12:32 PM` | `07:16:41Z`; last seen advanced to `12:43 PM` |
| Device Detail / `BG-04_R1_DEVICE_DETAIL` | `07:17:17Z–07:19:59Z` | 5 / 0 | No projected change; last seen stayed `12:43 PM` | `07:21:03Z`; last seen advanced to `12:48 PM` |
| Location / `BG-04_R2_LOCATION` | `07:28:56Z–07:31:39Z` | 5 / 0 | No projected change | `07:32:53Z`; latest fix advanced `12:56 PM → 1:02 PM` |
| Screen Time / `BG-04_R1_SCREEN_TIME` | `07:36:43Z–07:39:25Z` | 5 / 0 | No projected change; upload stayed `12:18 PM`, totals stayed `8h 32m` / `75h 20m` | `07:57:54Z`; upload advanced to `1:19 PM`, totals to `9h 32m` / `76h 20m` |

- **Dashboard/Devices:** automatic in-app UI change is consistent with the source-derived 60-second polling. No backend receipt series was available, so precise receipt→render propagation is unproven.
- **Device Detail/Location/Screen Time:** no automatic projected change during each 130-second window; one manual refresh fetched newer displayed data. This verifies fetch-on-open/manual behavior for the sampled values, not every possible hidden update path.
- **Screen Time causality:** the newer `1:19 PM` upload timestamp (`07:49:00Z`) predates the `07:57:54Z` refresh tap. The refresh revealed newer stored data; it did not cause or prove the upload. The manual sample occurred after the no-touch window and is not evidence of an update during that window.
- **Invalid first Location navigation:** `BG-04_R1_LOCATION` is preserved with zero Location product-evidence credit. A visible permission-status `Location` line was tapped at `07:22:48Z`; HAVEN remained on Device Detail. Verified scrolling then located the actual Manage Location row, and the valid run was separately named `BG-04_R2_LOCATION`.
- **Minimization:** Location history was fully compared and then reduced to 12 allowlisted telemetry values per projection. No coordinates/map or per-app identities were retained.
- **Approvals:** manual Child opening during windows: no; Child approval: no; new Android approval: no.
- **Final:** core execution TEST COMPLETED; observed refresh behavior VERIFIED; backend correlation incomplete; core official PARTIAL. BG-04-NI remains BLOCKED, so overall BG-04 is PARTIAL.

| Evidence | SHA-256 |
|---|---|
| `evidence/background/BG-04_R1_DASHBOARD/02_checkpoints.jsonl` | `97f52005ed8fb4b137b7b3d87fd9fa791eda7bd26cd8f22f47cbb1337b92aa8d` |
| `evidence/background/BG-04_R1_DASHBOARD/04_analysis.json` | `fc9b437367e358fe0eb58e279e0b51fd5b4db81b0c5687cd682901c5bf5e95e9` |
| `evidence/background/BG-04_R1_DEVICES/02_checkpoints.jsonl` | `23d1f30ccb376e82bb6d4beabcff91a00cea00f7cd0adbb4eba53e0470fd9682` |
| `evidence/background/BG-04_R1_DEVICES/04_analysis.json` | `c24393801893f8758d88496e0ec1724838a16926fd36e7d7e764637ebd6a5dfb` |
| `evidence/background/BG-04_R1_DEVICE_DETAIL/02_checkpoints.jsonl` | `14c94bf578dabc05038488efe09af3749764a8d5a7c946d097d912a22e76da6c` |
| `evidence/background/BG-04_R1_DEVICE_DETAIL/04_analysis.json` | `aafe963e9876ae5f9c22eecf844ea96af76726f509495799435f2e53ece47f65` |
| `evidence/background/BG-04_R1_LOCATION/04_invalidated_navigation.json` | `f116872cdf3927dc0644a57c861cbeb70f9e46b23faac66836a6be75ef5852da` |
| `evidence/background/BG-04_R2_LOCATION/02_checkpoints.jsonl` | `42b212a20b137aa1f7250da775bef3bd08e206f9979b1968b6de27b98556c11d` |
| `evidence/background/BG-04_R2_LOCATION/04_analysis.json` | `2c008adcccf80815214f3ac40a35e307a23481cadc13685e2d457c2d734521ad` |
| `evidence/background/BG-04_R2_LOCATION/04b_location_before_refresh.json` | `949cc84c770eeef186eea2b59d7f3cac5eee02bdc68f6311766ffc227f2dc2ff` |
| `evidence/background/BG-04_R2_LOCATION/06_refresh_action.json` | `2988949b02fdd320a47aae22d606809b546ff5bd7da93ac64f47d571ca58a89a` |
| `evidence/background/BG-04_R2_LOCATION/07_location_after_refresh.json` | `f3a6110404d3793785bc556d43a9609e4295e3d33d190fb4ae05eb1eebc77c96` |
| `evidence/background/BG-04_R1_SCREEN_TIME/02_checkpoints.jsonl` | `1ca86f60e36740c4773fa060ff7edc3b8952499d7dd90dd3d763bc14385dd458` |
| `evidence/background/BG-04_R1_SCREEN_TIME/03_no_touch_complete.json` | `b5cbe7c145ebab0393ba2d1be629be34e282af2e5b9143c820854693111ff2e0` |
| `evidence/background/BG-04_R1_SCREEN_TIME/04_analysis.json` | `baf87524a142acffac63d6d2fbfed512900d023dd4cd1f6d3678f3b89421dde8` |
| `evidence/background/BG-04_R1_SCREEN_TIME/04b_screen_time_before_refresh.json` | `efad02c1a7fb2a6e67e0996588df0461cdebf3ace445a956a9375934c0878dfe` |
| `evidence/background/BG-04_R1_SCREEN_TIME/06_refresh_action.json` | `dcd84cb2cb46a9fb581af07035096a7c85e66e4e592d3bdc0f030fd10daa2a29` |
| `evidence/background/BG-04_R1_SCREEN_TIME/07_screen_time_after_refresh.json` | `73780129f0a1e634fff75f0c905af9b13a031584c266ed0b97e3ab2d43e01fa4` |
| `evidence/background/BG-04_R1_SCREEN_TIME/08_screen_time_measurements.json` | `270cd70b92ff70a8e98e406a115a841c7588d698747513a6f030bbfc402feea5` |

### BG-04-NI and BG-05

- **BG-04-NI:** BLOCKED. No natural interruption was observed. Airplane mode, Wi-Fi, mobile data, data saver, router and other network/device settings were not changed. No offline/stale/recovery behavior is claimed.
- **BG-05:** BLOCKED. No reboot, power-cycle, app restart or boot simulation occurred. Static `BootReceiver.kt` presence is not runtime recovery evidence and is not counted as PASS.

### Background evidence integrity and privacy

- `evidence/background/privacy_scan.json`: PASS, no findings; SHA-256 `711c839ef72d4f683e401a40ef75ab1d6fdb2806f39a11306633d1b23784f2a4`.
- `evidence/background/EVIDENCE_MANIFEST_SHA256.json`: 159 artifacts, excluding the manifest itself; manifest SHA-256 `4f5069ed97d2bcc3ff2c838c918a0721dbe62d27b6cc00098e7885abd1619752`.
- No credentials, tokens, raw serials, coordinates, SSIDs, unrelated packages, notification copy, pairing material, SDP/ICE/signaling or per-app usage identities were retained.
- These results establish limited background behavior on the recorded devices and run conditions only. They do not generalize to force-stop, reboot, all Android/OEM devices, backend receipt timing or full PDF parity.
