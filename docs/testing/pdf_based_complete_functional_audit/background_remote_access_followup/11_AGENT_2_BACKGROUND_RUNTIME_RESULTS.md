# 11 — Agent 2 Background Runtime Results

## 1. Scope and execution identity

This report records the focused background runtime lane for official cases **BG-01 through BG-05**, including **BG-04-NI**. Agent 2 was stopped after baseline when the authoritative attachment prohibited command/policy/RPC/API triggers. The main agent continued the same lane; no additional subagent was launched.

The executable plan and append-only authoritative results are in [02_BACKGROUND_OPERATION_TEST_CASES.md](02_BACKGROUND_OPERATION_TEST_CASES.md). Prior-audit conclusions were treated only as regression hypotheses and were not copied as current proof.

## 2. Baseline and safety boundary

| Field | Recorded value |
|---|---|
| App | `com.parentcontrol.parent_control`, `1.0.0`, version code `1`, target SDK `36` |
| P0 | Existing Parent emulator, Android 17/API 37, UTC+05:30 |
| C0 | Existing Child Realme RMX2161, Android 12/API 31, UTC+05:30 |
| Repository | `main` at `03a2f7084bd09b131b5d91d1c64fcb94e45eac6b` |
| C0 Guardian | Native foreground service, notification ID `4101` |
| C0 Location | Native foreground service, notification ID `4202` |
| C0 Audio Assistance | Absent at baseline and throughout background observations |
| Existing permissions | Location fine/background/coarse, camera and microphone granted; Usage Access allowed |
| Backend | `UNAVAILABLE_NO_AUTHORIZED_INTERFACE` |
| Clock | Host/device UTC aligned in BG-01/BG-03/BG-04; 1-second offset recorded in BG-02 precondition |

No build, installation, source/configuration change, Git mutation, backend change, account/session/pairing change, permission change, device-setting change, app-data clear, uninstall, force-stop or reboot was performed. `Request device sync` was never tapped. No command, policy save, RPC/API call or backend/device trigger was used to manufacture evidence.

## 3. Results at a glance

| Case | Execution status | Product outcome | Official status |
|---|---|---|---|
| BG-01 | TEST COMPLETED | INCONCLUSIVE | PARTIAL |
| BG-02 | BLOCKED | BACKGROUND SURVIVAL INCONCLUSIVE | BLOCKED |
| BG-03 | PARTIALLY COMPLETED | INCONCLUSIVE | PARTIAL |
| BG-04 core | TEST COMPLETED | VERIFIED for observed refresh behavior only | PARTIAL |
| BG-04-NI | BLOCKED | INCONCLUSIVE | BLOCKED |
| BG-05 | BLOCKED | INCONCLUSIVE | BLOCKED |
| BG-04 overall | Core completed; NI blocked | VERIFIED for core refresh behavior only | PARTIAL |

No background case is PASS. This is not a full PDF-parity result.

## 4. BG-01 — normal Home backgrounding

- **Action/window:** `KEYCODE_HOME` at `2026-11-27T05:28:31Z`; 13 checkpoints from `05:29:11Z` to `05:42:11Z` (780 seconds).
- **Child:** launcher/Recents throughout; zero HAVEN foreground observations; network validated 13/13; package-scoped notification presence 13/13.
- **Native services:** Guardian present/foreground 13/13; Location present/foreground 13/13; Audio Assistance absent 13/13.
- **Parent:** Dashboard absolute last-seen values advanced to `Nov 27, 2026 10:56 AM`, `11:01 AM`, and `11:06 AM` without manual refresh.
- **Verified:** Guardian continuity, Location continuity, and automatic Parent UI change.
- **Not verified:** successful backend heartbeat receipt, heartbeat intervals, and exact server-to-Parent propagation. Parent UI timestamps are not backend receipt evidence.
- **Approvals:** no manual Child opening during the window; no Child approval; no new Android approval.
- **Disposition:** PARTIAL because an important heartbeat/receipt measurement remains unavailable.

Primary evidence: `evidence/background/BG-01_R1/07_analysis.json` and `evidence/background/BG-01_R1/05_checkpoints.jsonl`.

## 5. BG-02 — Recents task removal

- Initial Recents probes found no HAVEN task, so the case was not started.
- Between cases, HAVEN was opened normally at `05:47:42Z` and returned Home at `05:47:50Z` to recreate the approved precondition.
- Exactly one task-card-like HAVEN candidate was then verified.
- A rightward swipe at `05:49:17Z` did not remove it.
- A longer leftward swipe at `05:53:14Z` also did not remove it.
- The case stopped at `05:53:20Z`. No force-stop, Clear all, OEM cleaner, settings change or further improvised gesture was used.
- No 12-minute post-removal observation began.

**Disposition:** execution BLOCKED; BACKGROUND SURVIVAL INCONCLUSIVE. Guardian and Location survival after actual task removal are **NOT TESTED**, not verified and not failed. A successfully executed swipe is not a product pass.

Primary evidence: `evidence/background/BG-02_R1/03_stop.json`, `04_action_timeline.json`, and `04b_action_timeline.json`.

## 6. BG-03 — screen-off operation

- **Action/window:** screen off at `2026-11-27T06:26:05Z`; 12 checkpoints from `06:26:20Z` to `06:38:20Z` (720 seconds).
- **Child:** screen asleep at every checkpoint; zero HAVEN foreground observations; package-scoped notification presence 12/12.
- **Native services:** Guardian present/foreground 12/12; Location present/foreground 12/12; Audio Assistance absent 12/12.
- **Heartbeat:** Parent last-seen advanced to `11:57 AM` and `12:02 PM`; backend heartbeat receipt remains unproven.
- **Location before refresh:** recorded/received `12:20 PM` (`06:50:00Z`), GPS, `±8.1 m`, Recent.
- **Location after one refresh at `06:52:50Z`:** recorded `12:21 PM`, received `12:22 PM`, GPS, `±8.2 m`, Recent.
- **Freshness scope:** the displayed fixes are fresh relative to `t0`, but were captured after the 12-minute observation. They do not prove an in-window fix or independently prove screen state at the later capture. No executor Child opening occurred.
- **Usage:** the visible pre-refresh upload time (`05:48:00Z`) predates `t0`. A manual refresh changed Today `7h 50m → 8h 32m` and Last 7 days `73h 59m → 75h 20m`; the after-refresh upload timestamp was not visible. No natural post-`t0` upload was proven.
- **Controlled upload:** BLOCKED. No `Request device sync`, command, policy save, RPC/API or substitute trigger was used.
- **Approvals:** no manual Child opening during observation; no Child approval; no new Android approval.

**Disposition:** execution PARTIALLY COMPLETED; official PARTIAL. Guardian/Location in-window continuity is VERIFIED; heartbeat is INCONCLUSIVE; usage upload is NOT VERIFIED. BG-03 cannot be PASS while its mandatory controlled-upload subcase remains blocked.

Primary evidence: `evidence/background/BG-03_R1/11_bg03_measurements.json` and `evidence/background/BG-03_R1/07_analysis.json`.

## 7. BG-04 — Parent refresh behavior

Each valid surface received a 130-second no-touch window with five checkpoints and zero Parent touch events.

| Surface | No-touch result | Manual refresh result |
|---|---|---|
| Dashboard | Absolute last seen advanced `12:22 PM → 12:27 PM` | At `07:01:13Z`, displayed last seen remained `12:27 PM` |
| Devices | Absolute last seen advanced `12:27 PM → 12:32 PM` | At `07:16:41Z`, last seen advanced to `12:43 PM` |
| Device Detail | No projected change; last seen stayed `12:43 PM` | At `07:21:03Z`, last seen advanced to `12:48 PM` |
| Location | No projected change | At `07:32:53Z`, latest fix advanced `12:56 PM → 1:02 PM` |
| Screen Time | No projected change | At `07:57:54Z`, upload advanced `12:18 PM → 1:19 PM`; Today `8h 32m → 9h 32m`; Last 7 days `75h 20m → 76h 20m` |

Dashboard/Devices automatic UI changes are consistent with in-app 60-second polling. Device Detail, Location and Screen Time showed fetch-on-open/manual behavior for the sampled values. Backend receipt correlation is unavailable, so precise receipt→render timing is not claimed.

The Screen Time upload timestamp shown after refresh corresponds to `07:49:00Z`, before the `07:57:54Z` refresh tap. The refresh revealed newer stored data; it did not cause or prove the upload. This manual sample was outside the no-touch window.

The first Location navigation attempt is preserved as invalid with zero product credit: it selected a permission-status `Location` line and remained on Device Detail. Verified scrolling then located the actual Manage Location row, and the valid run was separately named `BG-04_R2_LOCATION`.

C0 was not opened or unlocked by the executor during BG-04. Snapshots show it awake on launcher/Recents with Guardian and Location foreground. It had been screen-off during BG-03 but was awake by BG-04; continuous screen-off behavior is not claimed.

**Disposition:** core execution TEST COMPLETED; observed refresh behavior VERIFIED; core official PARTIAL because backend correlation is incomplete. BG-04-NI is BLOCKED, so overall BG-04 is PARTIAL.

## 8. BG-04-NI and BG-05

- **BG-04-NI:** BLOCKED. No natural network interruption occurred. Network/device settings were not changed, and no offline/stale/recovery behavior is claimed.
- **BG-05:** BLOCKED. No approved reboot or boot-simulation procedure existed. No reboot, power-cycle or app restart was performed. Static boot-receiver source is not runtime recovery proof.

## 9. Evidence integrity and privacy

- Full per-file SHA-256 index: `evidence/background/EVIDENCE_MANIFEST_SHA256.json` (159 artifacts, excluding the manifest itself).
- Manifest SHA-256: `4f5069ed97d2bcc3ff2c838c918a0721dbe62d27b6cc00098e7885abd1619752`.
- Privacy scan: `evidence/background/PRIVACY_SCAN.json`, PASS with no findings.
- Location history was fully compared and then minimized to 12 allowlisted telemetry values per projection. No coordinates/map were retained.
- No credentials, tokens, raw serials, SSIDs, unrelated packages, notification contents, pairing material, signaling payloads or per-app usage identities were retained.

## 10. Readiness conclusion

The installed build demonstrated native Guardian and Location foreground-service continuity during normal Home backgrounding and during the observed screen-off window. Parent Dashboard/Devices changed automatically, while Device Detail/Location/Screen Time required a fetch for the sampled values. Recents removal, reboot recovery, natural network interruption, controlled usage upload and backend heartbeat receipt remain unproven or blocked.

These findings apply only to the recorded devices, installed build and observed conditions. They do not generalize to force-stop, reboot, all Android/OEM devices, backend timing or complete PDF feature parity. No remediation was implemented; owner review and separate authorization are required before any fix.
