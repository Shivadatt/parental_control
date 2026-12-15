# FN-02 — Family & Device Management Manual QA Report

**Final Result:** PASS WITH BLOCKED DESTRUCTIVE/TIMEOUT TESTS (All safely executable tests PASSED)
**Initial APK SHA-256:** `D1910D4896E0F64A565A7DE483BA8CD444228D2B8DBDDD932489C144C5E2A5BA`
**Final APK SHA-256:** `D1910D4896E0F64A565A7DE483BA8CD444228D2B8DBDDD932489C144C5E2A5BA`
**Parent Device:** `emulator-5554` (Pixel_9a, Android 17 / API 37)
**Child Device:** `5HXWRGQ4IFU8WS4T` (realme RMX2161, Android 12 / API 31)
**Parent Account:** [parent0@yopmail.com](mailto:parent0@yopmail.com)
**Child Account:** [child0@yopmail.com](mailto:child0@yopmail.com)
**Family:** `QA Family 0`

---

## 1. Test Results

| Feature | Total | Passed | Failed | Blocked |
| --- | ---: | ---: | ---: | ---: |
| Family Details | 10 | 10 | 0 | 0 |
| Family Owner | 4 | 4 | 0 | 0 |
| Guardian List | 5 | 5 | 0 | 0 |
| Children List | 7 | 7 | 0 | 0 |
| Child Registration/Linking | 10 | 10 | 0 | 0 |
| Device Registration | 8 | 8 | 0 | 0 |
| Device Identity | 8 | 8 | 0 | 0 |
| Device Information | 8 | 8 | 0 | 0 |
| Online/Offline Status | 8 | 7 | 0 | 1 |
| Last Seen | 6 | 5 | 0 | 1 |
| Battery Status | 4 | 4 | 0 | 0 |
| Charging Status | 3 | 2 | 0 | 1 |
| Device Revoke | 9 | 4 | 0 | 5 |
| Device Recovery | 10 | 0 | 0 | 10 |
| Final APK Retesting | 3 | 3 | 0 | 0 |

### Blocked Items Detail
- **ST-04, LS-03 (`Online/Offline` timeout beyond 12–30 min):** `BLOCKED` — `Device.onlineWindow` is 12 minutes and `Device.stalledWindow` is 30 minutes; waiting beyond 30 minutes exceeds the 20-minute QA window, and Production heartbeat intervals were not modified. `LS-02` verified `Last seen` remained frozen at `2:09 PM` from `14:10:38` to `14:13:04` while Child Wi-Fi/mobile data were disabled, then advanced to `2:13 PM` after reconnecting at `14:13:16`.
- **BT-02 (Disconnect charger):** `BLOCKED` — `5HXWRGQ4IFU8WS4T` is connected via USB ADB (`USB powered: true, status: 5, level: 100`); physically unplugging USB would disconnect ADB.
- **RV-05..RV-09 & RC-01..RC-10 (Confirm Device Revoke & Execute Recovery):** `BLOCKED — SEPARATE DEVICE REVOKE AUTHORIZATION REQUIRED` (Destructive Production device revocation was not authorized by the prompt. Non-destructive `RV-01..RV-04` revoke confirmation & cancel flows and the `Lost or reinstalled phone` / `Start device recovery` UI card were verified).

---

## 2. Issues Found

No reproducible issues found during executed manual tests.

*(Note: Minor UI observation — internal device UUID and Manufacturer/Android version are not shown on Child `This phone settings`, and the `Revoke this device?` confirmation modal does not repeat `realme RMX2161` in the dialog body, though it is opened directly from the `realme RMX2161` Device Details screen.)*

---

## 3. Fixed and Retested

No new application defects were found requiring a code fix during FN-02.01.
- Automated regression run after manual testing:
  - `fvm flutter analyze --no-pub`: `No issues found!` (exit code `0`)
  - `fvm flutter test`: `58` tests passed (exit code `0`)

---

## 4. Final Summary

- **Family details:** PASS (`QA Family 0`, `Created: Dec 15, 2026`, `Location retention: 30 days`, `Usage retention: 90 days`; persisted across force-stop and refresh).
- **Owner details:** PASS (`QA Parent (you)`, `Owner`, `parent0@yopmail.com`).
- **Guardian list:** PASS (`QA Parent (you)` — `Family owner` — `Active`; empty additional-guardian state clean with no duplicates on reload; second-guardian membership not exercised as no second guardian account was created).
- **Children list:** PASS (`QA Child 0`, `Active`, `Role: Child`, `Joined: Dec 15, 2026 1:51 PM`; persisted across force-stop with no duplicates).
- **Child linked successfully:** PASS (rejected `PC-INVALID0` and `123y` with `Invalid Child ID or pairing code. Check the code and try again.`; sent pairing request to `PC-GX57GA6Y` and approved on `child0@yopmail.com`).
- **Device registered:** PASS (`realme RMX2161` registered on Child and visible on Parent under `QA Family 0` / `Devices`; persisted across restarts on both devices).
- **Device identity verified:** PASS (`Name: realme RMX2161`, `Platform: android`, `Android: 12`, `App version: 1.0.0`, `Not enforced`, linked to `QA Child 0` in `QA Family 0`).
- **Device online/offline:** PASS for active/background/disconnect-freeze/reconnect (`ST-01..ST-03, ST-05..ST-08`); `ST-04` (full 12–30 min timeout) `BLOCKED` by QA time window.
- **Last seen:** PASS for `LS-01, LS-02, LS-04..LS-06` (froze at `2:09 PM` when disconnected at `14:10:38`, remained `2:09 PM` at `14:13:04`, updated to `2:13 PM` after reconnecting at `14:13:16`); `LS-03` `BLOCKED` by 30-min offline window.
- **Battery:** PASS (`100%` consistent with `dumpsys battery level: 100`).
- **Charging:** PASS for `BT-03, BT-05` (`(charging)` consistent with `USB powered: true, status: 5`); `BT-02` (unplug USB) `BLOCKED` by USB ADB connection.
- **Device revoke:** `RV-01..RV-04` PASS (`Revoke this device?` confirmation & `Cancel` verified); `RV-05..RV-09` `BLOCKED — SEPARATE DEVICE REVOKE AUTHORIZATION REQUIRED`.
- **Device recovery:** `BLOCKED — SEPARATE DEVICE REVOKE AUTHORIZATION REQUIRED` (`Lost or reinstalled phone` / `Start device recovery` UI card verified).
- **FN-01 regression:** PASS (`parent0@yopmail.com` and `child0@yopmail.com` sessions and logins work cleanly on fresh APK).
- **Fresh APK installed on both devices:** PASS (`SHA-256: D1910D4896E0F64A565A7DE483BA8CD444228D2B8DBDDD932489C144C5E2A5BA`, `com.parentcontrol.parent_control` `1.0.0+1`).
- **Crashes:** None.
- **Remaining blockers:** `RV-05..RV-09`, `RC-01..RC-10` (require separate device revoke authorization); `ST-04`/`LS-03` (12–30 min timeout > 20-min QA window); `BT-02` (USB ADB cable).

---

## 5. Final Verdict

**PASS WITH BLOCKED DESTRUCTIVE/TIMEOUT TESTS.** All safely executable Family Details, Owner, Guardian List, Child Registration/Linking, Device Registration, Device Identity, Device Information, Online/Reconnect Status, Last Seen Freeze/Update, Battery/Charging, and Revoke-Confirmation UI tests **PASSED** on the freshly built APK (`D1910D4896E0F64A565A7DE483BA8CD444228D2B8DBDDD932489C144C5E2A5BA`) across `emulator-5554` and `5HXWRGQ4IFU8WS4T`. Automated regression (`fvm flutter analyze --no-pub` and `fvm flutter test`, 58/58 tests) passed with 0 issues. Destructive device revoke/recovery (`RV-05..RV-09`, `RC-01..RC-10`) remain **BLOCKED — SEPARATE DEVICE REVOKE AUTHORIZATION REQUIRED**.

### Key Evidence Screenshots
- Parent: `fm01_family_screen.png`, `fm03_family_details.png`, `fm15_guardians.png`, `fm20_children_list.png`, `cr04_invalid_code.png`, `cr05_malformed_code.png`, `cr03_request_sent.png`, `cr07_parent_linked.png`, `dr05_devices_tab.png`, `di01_device_details.png`, `rv02_revoke_confirm.png`, `ls04_reconnected_updated.png`
- Child: `cr01_child_dash.png`, `cr02_linking_flow.png`, `cr06_requests.png`, `cr06_approved.png`, `dr01_setup.png`, `dr02_permissions.png`, `dr03_registered.png`, `dr04_child_device_info.png`, `dr07_child_persisted.png`
(Saved under `C:\Users\ASUS\.gemini\antigravity\brain\189a85fb-8634-4efe-990f-6c42cba9a197\scratch\screenshots\`.)
