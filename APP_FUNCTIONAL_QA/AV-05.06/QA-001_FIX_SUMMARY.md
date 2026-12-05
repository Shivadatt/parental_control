# `HAVEN-QA-001` — Fix Summary

- **Modified Production File:** `lib/features/role_selection/role_selection_page.dart`
- **New Focused Test File:** `test/features/role_selection/role_selection_page_test.dart`
- **Fix Details:**
  - Replaced the fixed equal-width `Row` in both `Parent Mode` and `Child Mode` `_RoleOptionCard` action blocks with a shared `_RoleActionRow` widget (`LayoutBuilder`).
  - When `constraints.maxWidth < 320 || textScale > 1.0` (which covers `360dp` `RMX2161` where card inner width is `~288dp`, as well as smaller `320dp` viewports and scaled text), `_RoleActionRow` stacks `Sign in` and `Create account` vertically in a full-width `Column` (`SizedBox(height: 10)`), giving `"Create account"` the full `288dp` (`~240dp` text space) on `RMX2161` without truncation.
  - On wider viewports (`constraints.maxWidth >= 320` at `1.0x` text scale, e.g. `411dp`+ phones/tablets), it preserves the side-by-side `Row` with `flex: 2` (`Sign in`) and `flex: 3` (`Create account`).
- **Preserved:** Intended visual design, button height (`>= 48dp`), spacing (`10dp`), accessibility, and `AppButton` shared widget untouched.
