# `HAVEN-QA-001` — Regression & Static Analysis Results

1. **Focused Test Command:**
   `C:\Users\ASUS\fvm\versions\3.44.6\bin\flutter.bat test test/features/role_selection/`
   - **Exit Code:** `0` (`9/9` passed)
   - `role_selection_controller_test.dart`: `7/7` passed
   - `role_selection_page_test.dart`: `2/2` passed:
     - `RMX2161 logical viewport (360x800) displays full Create account labels without truncation` (`didExceedMaxLines == false` for both `'Sign in'` and `'Create account'`, height `>= 48dp`)
     - `smaller supported viewport (320x640) stacks role actions vertically without overflow`

2. **Focused Analyzer Command:**
   `C:\Users\ASUS\fvm\versions\3.44.6\bin\flutter.bat analyze lib/features/role_selection/role_selection_page.dart test/features/role_selection/role_selection_page_test.dart`
   - **Exit Code:** `0` (`No issues found! (ran in 2.0s)`)

3. **Broader Suite & Physical Device Note:**
   - Broader project-wide `flutter test` / `flutter analyze` suites were **not** run (focused scope only).
   - Physical `RMX2161` (`5HXWRGQ4IFU8WS4T`) was **not** reinstalled/re-tested in this phase to preserve its protected `ankit1` / `demo` enrollment and `AV-05.06` restriction (`"Do not reset, reinstall, clear data, unlink or repurpose RMX2161"`).
