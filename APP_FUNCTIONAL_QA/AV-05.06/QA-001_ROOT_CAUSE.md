# `HAVEN-QA-001` — Root Cause Analysis

- **Observed Defect:** On physical `realme RMX2161` (`1080x2400`, density `480`, `360dp` logical width), the `"Create account"` button in both `Parent Mode` and `Child Mode` cards on `RoleSelectionPage` truncated with ellipsis to `"Create acc..."` ([rmx_role_selection.png](file:///D:/parentcontrol_app/APP_FUNCTIONAL_QA/screenshots/rmx_role_selection.png)).
- **Exact Code Root Cause:**
  1. In `lib/features/role_selection/role_selection_page.dart` (`L151-172` and `L181-202`), both cards placed `'Sign in'` and `'Create account'` inside a fixed `Row` with equal `Expanded` children (`flex: 1`) and `SizedBox(width: 10)`.
  2. At `360dp` screen width (`40dp` `SingleChildScrollView` horizontal padding + `32dp` `SectionCard` horizontal padding = `288dp` inner width), each equal `Expanded` button received only `139dp` width.
  3. With Material 3 `FilledButton` horizontal padding (`48dp`), only `~91dp` remained for text inside `AppButton` (`lib/core/widgets/app_button.dart:42`, `Flexible(child: Text(label, overflow: TextOverflow.ellipsis))`), which was narrower than `"Create account"`, causing `"Create acc..."` truncation.
