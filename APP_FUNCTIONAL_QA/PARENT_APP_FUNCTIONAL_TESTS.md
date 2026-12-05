# Parent App Functional Tests

*(Executed on supplemental `emulator-5554`; physical `Google Pixel 9a` not connected.)*

| Test ID | App | Preconditions | Exact UI Steps | Expected Result | Actual Result | Status | Evidence |
|---|---|---|---|---|---|---|---|
| `PAR-QA-01` | Parent *(Emu)* | App launched | Launch app -> observe `RoleSelectionPage` | `Parent Mode` & `Child Mode` cards with `Sign in` / `Create account` | Rendered cleanly (`Create account` fits on `1080x2424`) | **PASS** *(Emu)* | `qa_evidence/AV-05.01/10_screenshots/parent_ready.png` |
| `PAR-QA-02` | Parent *(Emu)* | On `RoleSelectionPage` | Tap `Parent Mode -> Sign in` -> tap `Sign in` empty | Opens `Continuing as Parent mode`; shows `Email is required`, `Password is required` | Rendered banner + both inline errors | **PASS** *(Emu)* | `qa_evidence/AV-05.01/10_screenshots/parent_login.png`, `parent_offline.png` |
| `PAR-QA-03` | Parent *(Emu)* | On `Sign in` | Disable Wi-Fi/Data -> observe offline banner -> re-enable Wi-Fi/Data | `You are offline` appears then clears automatically | Appeared immediately and cleared on restore | **PASS** *(Emu)* | `qa_evidence/AV-05.01/10_screenshots/parent_offline.png`, `parent_online_restored.png` |
| `PAR-QA-04` | Parent *(Emu)* | On `Sign in` | Tap `New here? Create an account` -> enter Display name -> toggle eye icon -> tap `Create account` | Opens `Email verification comes first` (`Parent mode`); eye icon reveals password; inline errors appear | Rendered banner, revealed password (`ad-email12366`), showed `Email is required` & `Confirm the password` | **PASS** *(Emu)* | `APP_FUNCTIONAL_QA/screenshots/emu_register.png`, `emu_register_validation3.png` |
| `PAR-QA-05` | Parent | Authenticated Parent account | Sign in -> verify Dashboard, Family, Devices, Policies, Quota, Bedtime, Restrictions, Pairing, Remote Access UI | Displays live family/device/policy/remote-assistance state | Blocked: app is signed out; creating or reusing Prod accounts prohibited | **BLOCKED** | `BLOCKED_AND_NOT_TESTED.md` |
