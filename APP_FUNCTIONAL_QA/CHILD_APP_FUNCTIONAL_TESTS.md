# Child App Functional Tests

*(Executed on physical `5HXWRGQ4IFU8WS4T` `realme RMX2161`, Android 12, API 31.)*

| Test ID | App | Preconditions | Exact UI Steps | Expected Result | Actual Result | Status | Evidence |
|---|---|---|---|---|---|---|---|
| `CHD-QA-01` | Child | App launched | Launch app -> observe `RoleSelectionPage` | `Parent Mode` & `Child Mode` cards with readable buttons | Cards render & show `Last choice on this device: Child Mode`, **but** `"Create account"` truncates to `"Create acc..."` on `1080x2400` (`HAVEN-QA-001`) | **FAIL** *(UI truncation)* | `APP_FUNCTIONAL_QA/screenshots/rmx_role_selection.png` |
| `CHD-QA-02` | Child | On `RoleSelectionPage` | Tap `Child Mode -> Sign in` -> tap `Sign in` empty | Opens `Continuing as Child mode`; shows `Email is required`, `Password is required` | Rendered banner + both inline errors | **PASS** | `qa_evidence/AV-05.01/10_screenshots/child_login_validation.png` |
| `CHD-QA-03` | Child | On `Sign in` | Disable Wi-Fi/Data -> observe offline banner -> re-enable Wi-Fi/Data | `You are offline` appears then clears on reconnect | Appeared (`child_offline.png`) and cleared after reconnect (`child_online_restored2.png`) | **PASS** | `qa_evidence/AV-05.01/10_screenshots/child_offline.png`, `child_online_restored2.png` |
| `CHD-QA-04` | Child | On `Sign in` | Tap `New here? Create an account` -> tap `Create account` empty | Opens `Child mode` signup; validates all 4 empty fields | Showed `Display name is required`, `Email is required`, `Password is required`, `Confirm the password` | **PASS** | `qa_evidence/AV-05.01/10_screenshots/child_register2.png`, `child_register_validation.png` |
| `CHD-QA-05` | Child | Authenticated Child account | Sign in -> verify Child Home, Rules/Policy, Quota/Bedtime, Requests, Settings, Remote Consent, Self-Test | Displays live Child enrollment, policy, and consent state | Blocked: app is signed out; creating or reusing Prod accounts / resetting `RMX2161` prohibited | **BLOCKED** | `BLOCKED_AND_NOT_TESTED.md` |
