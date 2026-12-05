# Blocked & Not Tested Functionalities

| Area | Status | Exact Blocker |
|---|---|---|
| Authenticated Parent Dashboard, Family, Devices, Policies, Quota UI, Bedtime UI, App Restrictions, Pairing screens (`PAR-QA-05`) | **`BLOCKED`** | `emulator-5554` is signed out; creating/reusing Production accounts and mutating policies/pairing are prohibited (`Section 6`); physical `Google Pixel 9a` not connected. |
| Authenticated Child Dashboard, Enrollment status, Policy/Quota/Bedtime UI, Consent UI, Self-Test (`CHD-QA-05`) | **`BLOCKED`** | `RMX2161` (`5HXWRGQ4IFU8WS4T`) is signed out; creating/reusing Production accounts or clearing/resetting `RMX2161` (`ankit1`/`demo`) is prohibited (`Section 3` & `6`). |
| Parent-to-Child & Child-to-Parent live integration (`INT-QA-01`, `INT-QA-02`, `INT-QA-04`) | **`BLOCKED`** | Requires authenticated paired Parent + Child accounts & non-protected Child device. |
| Remote Audio/Video live capture & Video consent (`INT-QA-03`) | **`BLOCKED`** | `RISK-01` / `VID-005` (`kVideoAssistanceEnabled=false`), Audio release `NOT GRANTED`, `AUD-005` `OPEN`, and live capture prohibited (`Section 4` & `6`). |
| Domain / Website restriction UI | **`NOT TESTED`** *(Not implemented)* | Website/domain blocking is not implemented in HAVEN (`AV-04.04-A0`). |
