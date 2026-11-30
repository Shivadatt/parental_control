# Blocked, Not Tested and Missing Features

This register separates unavailable test conditions from confirmed absence. Counts reconcile to `04_RUNTIME_TEST_EXECUTION_RESULTS.md` and `FINAL_FEATURE_MATRIX.json`.

## 1. Blocked cases

| Test | Feature | Blocking condition |
|---|---|---|
| DASH-03 | Cached/offline/error distinction | No approved reversible offline/error path was available; cached/offline behavior was not induced. |
| APP-03 | Block selected app | Actual package suspension requires Device Owner, which is unavailable; no policy mutation was performed. |
| APP-04 | Unblock selected app | Actual package restoration could not be tested without a managed blocked state and Device Owner. |
| APP-07 | Fixed downtime/schedule | No existing named blocked rule or authorized reversible persistent schedule mutation was available. |
| APP-08 | Overnight schedule semantics | Overnight schedule semantics could not be exercised without a configured rule and safe restoration authorization. |
| APP-09 | Always Allowed | The Allowed-app picker refused selection because no snapshot existed; block-all mutation and Device Owner enforcement were unavailable. |
| APP-10 | Immediate restriction latency | Immediate restriction latency could not be tested because actual suspension is unsupported without Device Owner. |
| APP-16 | Location-based downtime | No location-based downtime workflow was found; physical movement and persistent policy mutation were not authorized. |
| POL-01 | Policy save/delivery | Policy save/delivery required a persistent mutation for which exact restoration authorization was unavailable. |
| POL-02 | Acknowledgement versus enforcement | Acknowledgement-versus-enforcement could not be exercised with a configured managed rule on this Device Admin-only device. |
| POL-03 | Schedule boundary | Schedule-boundary enforcement could not be run without a configured rule and Device Owner. |
| POL-05 | Managed actual block | Managed actual blocking is unavailable without Device Owner; stored policy flags were not credited as enforcement. |
| POL-06 | Block-all exceptions | Block-all exceptions could not be exercised without a snapshot, managed enforcement and authorized mutation. |
| LOC-09 | Geofence entry alert | No authorized safe physical outside-to-inside transition occurred; no mock location was used. |
| LOC-10 | Geofence exit alert | No authorized safe physical inside-to-outside transition occurred; entry precondition also did not occur. |
| CAM-03 | Camera transport interruption/recovery | No approved reversible network interruption/recovery path was available. |
| ALT-02 | Low-battery alert | Existing low-battery alerts rendered, but no safe battery-depletion trigger was authorized or executed. |
| ALT-03 | Offline alert versus presence | No approved exact network interruption/restoration path was available. |
| ALT-04 | Geofence alert family | No safe physical geofence entry transition occurred. |
| ALT-05 | Geofence exit alert family | No safe physical geofence exit transition occurred. |
| PRV-06 | Export/deletion/purge safeguards | Export/deletion controls and warnings were inspected only; raw JSON export, deletion and purge were prohibited. |

## 2. Not tested

| Test | Feature | Why not independently executed |
|---|---|---|
| USG-05 | Background usage upload | A controlled background usage upload was not observed; report rendering is not credited as upload proof. |
| AUD-05 | Child Stop sharing | Stop sharing was executed independently for video, not for an audio-only session. |

## 3. Confirmed missing workflow families

| Test | Feature | Runtime/source confirmation |
|---|---|---|
| USG-06 | Per-app mobile-data usage | No per-app mobile-data usage report was found; foreground duration was not substituted for network-data usage. |
| APP-05 | Shared selected-app allowance | No shared selected-app combined allowance control or payload was found. |
| APP-06 | Individual per-app time budget | No individual per-app minute budget was found; recurring schedules are not usage budgets. |
| APP-11 | Duration options | No Instant Block duration/expiry selector was found. |
| APP-12 | Manual off | No dedicated manual-off workflow was found; ordinary policy editing was not relabeled as Instant Block control. |
| APP-13 | New-install alert | No new-install alert workflow was found and no install was performed to manufacture evidence. |
| APP-14 | Automatic new-app blocking | No automatic new-app blocking workflow was found; install-dependent execution was not authorized. |
| APP-15 | Restricted-app request/review | Child Requests contains linking/assistance requests only; no restricted-app request or Parent review inbox exists. |
| LOC-13 | Driving/speed/risky events | No driving/speed/hard-braking/acceleration workflow was found on inspected HAVEN surfaces. |
| CAM-05 | Front/rear camera switch | Only the front-camera path was found; no rear-camera switch exists. |
| CAM-06 | Rotate/full-screen/flashlight | No rotate/full-screen/flashlight workflow was found. |
| AUD-07 | Recording/management absence | No recording/save/manage workflow exists; runtime disclosure states that nothing is recorded. |
| MIR-01 | Screen-mirroring initiation | No screen-mirroring initiation control exists; camera video was not substituted. |
| MIR-02 | Android consent/session token | No HAVEN MediaProjection consent/token path was found. |
| MIR-03 | Changing screen content/audio/teardown | No mirrored-screen media/control/teardown workflow was found. |
| NTF-01 | Supported-app notification sync | No Child supported-app notification synchronization exists. |
| NTF-02 | App-wise selection/mute | No app-wise notification selection/mute workflow exists; Parent reminder switches are local only. |
| NTF-03 | Notification content/previews | No Child notification-content/preview synchronization exists; safety alerts were not treated as message sync. |
| SOC-01 | Keyword alert | No social keyword alert workflow exists. |
| SOC-02 | App Detection/Keyword Management | No App Detection/keyword management surface exists; package blocking is not social detection. |
| SOC-03 | Supported-app/version/language limits | No supported-social-app/version/language configuration exists. |
| IMG-01 | Gallery image scanning | No Gallery/image-scanning workflow exists; camera permission was not treated as image detection. |
| CALL-01 | Calls/SMS monitoring | No Calls/SMS monitoring workflow exists. |
| CALL-02 | Call filtering | No call-filter/screening workflow exists; package suspension is not call filtering. |
| WEB-01 | Website blacklist/whitelist | No website blacklist/whitelist workflow exists. |
| WEB-02 | Browsing history/URLs | No browsing URL/history workflow exists; foreground duration is not browsing history. |
| WEB-03 | Blocked-site alert | No blocked-site alert workflow exists. |
| WEB-04 | Safe search/AI chat/website time controls | No safe-search/AI-chat/website-time control workflow exists. |
| ALT-01 | Extra-time/access request | No restricted-app extra-time/access request workflow exists. |
| ALT-06 | Blocked-app attempt alert | No blocked-app attempt alert can be generated on this unmanaged device and no such workflow was found. |
| ALT-07 | New-install alert | No new-install alert workflow exists and no install was performed. |
| ALT-09 | Permission/update alert versus status tile | No permission/update alert generator was found; permission tiles and version display are status surfaces, not alerts. |
| ALT-10 | App-update notice | No app-update-required notice pipeline was found; version 1.0.0 display is not an update alert. |
| ALT-11 | Family Chat/SOS/Focus Mode | No Family Chat, SOS or Focus Mode workflow exists. |
| BG-05 | Screen mirroring | No screen-mirroring/MediaProjection workflow exists. |

## 4. Capability and configuration limits, not automatic defects

- **Device Owner unavailable:** the Child has Device Admin only. Package suspension, quota blocking, bedtime enforcement and block-all behavior cannot be claimed on this device.
- **No TURN relay:** both media sessions displayed `Relay not configured`. Media worked on the tested network; restrictive-network/carrier-NAT reliability was not tested.
- **Parent emulator final availability:** the emulator shut down after disk-space pressure. The latest completed media run was clean, but FIN-01 remains PARTIAL because current Parent state was not re-verified.
- **Secure keyguard:** visible Child recovery was not agent-controlled; no PIN/face-unlock bypass was attempted.
- **Physical movement and battery/network manipulation:** no mock location, boundary crossing, battery drain or network interruption was used to manufacture evidence.

## 5. Evidence gaps retained as gaps

- No direct inbound RTP counters, deliberate camera scene change or harmless spoken audio phrase.
- No independently executed audio-only Child Stop sharing case.
- No controlled background usage upload.
- No complete geofence first-sample/boundary-transition sequence.
- No reboot recovery or approved network interruption/recovery run.
- No exact Android media-indicator/ongoing-notification wording capture.
- No password-change or MFA enrollment exercise.
