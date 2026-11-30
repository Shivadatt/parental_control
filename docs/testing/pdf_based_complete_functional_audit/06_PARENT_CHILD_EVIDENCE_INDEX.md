# Parent/Child Evidence Index

**Purpose:** navigate from each official test to sanitized runtime evidence without counting lane aliases as extra tests.  
**Privacy/integrity status:** PASS for lane 2, lane 3 and lane 4 at the reconciliation timestamp recorded in `evidence/evidence_reconciliation_summary.json`.

## 1. Evidence lanes

| Lane | Scope | Authoritative synthesis | Validation record |
|---|---|---|---|
| lane2 | Environment, permissions, location, geofence, background operation/recovery | `evidence/02_background_location_permissions_results.md` | `evidence/lane2/BG02_final_evidence_validation.json` |
| lane3 | Consented camera/audio, Parent receive-only behavior, Stop sharing and Parent End | `03_remote_access_results.md` | `evidence/lane3/L4_MEDIA_final_evidence_validation.json` |
| lane4 | Parent features, Child settings/rules, package validation, request cancel/stale target | `evidence/04_parent_features_results.md` | `evidence/lane4/L4_final_evidence_validation.json` |

## 2. High-value two-device artifacts

| Evidence | Parent side | Child side | What it establishes |
|---|---|---|---|
| `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json` | Live label, receive-only capture state, nonblack/varying frame metrics | Consent/Join and active camera state | Actual changing Parent-rendered video, not just signalling |
| `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` | Live/playback state and inactive Parent capture | Recording/service active after Join | Audio receive-path state; audible phrase/RTP remains unproven |
| `evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json` | End/terminal progression | Stop sharing clean in 1.759 s | Child-controlled stop path |
| `evidence/lane4/L4_032_cold_parent_waiting.ui.txt` + `L4_032_cold_child_result.ui.txt` | Pending request | Background pending request and Review control | Active cold-start request delivery |
| `evidence/lane4/L4_031_child_package_validation_summary.json` | No snapshot displayed | 343 installed / 341 accepted / 2 rejected, identities not retained | BUG-002 producer/validator mismatch |
| `evidence/lane2/BG01_summary.txt` | Heartbeat advanced | Background Guardian/Location services | Background telemetry |
| `evidence/lane2/BG06_child_monitor_summary.txt` | Parent heartbeat during screen-off window | Screen-off services/provider activity, no capture | Background operation without overstating upload proof |
| `evidence/lane2/FINAL_AUDIT_child.json` + network artifacts | Parent unavailable at final check | Launcher, Guardian/Location only, no camera/audio capture, validated network | Final Child safety state |

## 3. Official test-to-evidence map

| Test | Status | Evidence paths |
|---|---|---|
| ENV-01 | PASS | `evidence/lane2/BG_ENV_parent_identity.txt`<br>`evidence/lane2/BG_ENV_child_identity.txt`<br>`evidence/lane2/POST_BG06_parent.txt`<br>`evidence/lane2/POST_BG06_child.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ENV-02 | PARTIAL | `evidence/lane2/BG02_device_detail.ui.txt`<br>`evidence/lane2/BG02_child_final_visible.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ENV-03 | PARTIAL | `evidence/lane2/BG_ENV_parent_identity.txt`<br>`evidence/lane2/BG_ENV_child_identity.txt`<br>`evidence/lane2/POST_BG06_parent.txt`<br>`evidence/lane2/POST_BG06_child.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ENV-04 | PARTIAL | `evidence/lane2/BG_ENV_parent_identity.txt`<br>`evidence/lane2/BG_ENV_child_identity.txt`<br>`evidence/lane2/POST_BG06_parent.txt`<br>`evidence/lane2/POST_BG06_child.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| DASH-01 | PASS | `evidence/lane4/L4_002_dashboard.ui.txt`<br>`evidence/lane4/L4_003_dashboard_refreshed.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt`<br>`evidence/lane2/BG02_device_detail.ui.txt` |
| DASH-02 | PASS | `evidence/lane4/L4_002_dashboard.ui.txt`<br>`evidence/lane4/L4_003_dashboard_refreshed.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt`<br>`evidence/lane2/BG02_device_detail.ui.txt` |
| DASH-03 | BLOCKED | `evidence/lane4/L4_002_dashboard.ui.txt`<br>`evidence/lane4/L4_003_dashboard_refreshed.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt`<br>`evidence/lane2/BG02_device_detail.ui.txt` |
| DASH-04 | PASS | `evidence/lane4/L4_002_dashboard.ui.txt`<br>`evidence/lane4/L4_003_dashboard_refreshed.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt`<br>`evidence/lane2/BG02_device_detail.ui.txt` |
| USG-01 | PARTIAL | `evidence/lane4/L4_006_screen_time_settled.ui.txt`<br>`evidence/lane4/L4_007_usage_today.ui.txt`<br>`evidence/lane4/L4_007_usage_refreshed.ui.txt` |
| USG-02 | PARTIAL | `evidence/lane4/L4_006_screen_time_settled.ui.txt`<br>`evidence/lane4/L4_007_usage_today.ui.txt`<br>`evidence/lane4/L4_007_usage_refreshed.ui.txt` |
| USG-03 | PARTIAL | `evidence/lane4/L4_006_screen_time_settled.ui.txt`<br>`evidence/lane4/L4_007_usage_today.ui.txt`<br>`evidence/lane4/L4_007_usage_refreshed.ui.txt` |
| USG-04 | PARTIAL | `evidence/lane4/L4_006_screen_time_settled.ui.txt`<br>`evidence/lane4/L4_007_usage_today.ui.txt`<br>`evidence/lane4/L4_007_usage_refreshed.ui.txt` |
| USG-05 | NOT TESTED | `evidence/lane4/L4_006_screen_time_settled.ui.txt`<br>`evidence/lane4/L4_007_usage_today.ui.txt`<br>`evidence/lane4/L4_007_usage_refreshed.ui.txt` |
| USG-06 | NOT IMPLEMENTED | `evidence/lane4/L4_006_screen_time_settled.ui.txt`<br>`evidence/lane4/L4_007_usage_today.ui.txt`<br>`evidence/lane4/L4_007_usage_refreshed.ui.txt` |
| APP-01 | FAIL | `evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_030_child_settings_scrolled.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-02 | FAIL | `evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-03 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-04 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-05 | NOT IMPLEMENTED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-06 | NOT IMPLEMENTED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-07 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-08 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-09 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-10 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-11 | NOT IMPLEMENTED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-12 | NOT IMPLEMENTED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-13 | NOT IMPLEMENTED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-14 | NOT IMPLEMENTED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-15 | NOT IMPLEMENTED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| APP-16 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_011_restrictions_bottom.ui.txt`<br>`evidence/lane4/L4_012_allowed_picker.ui.txt`<br>`evidence/lane4/L4_031_child_package_validation_summary.json` |
| POL-01 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_021_child_rules.ui.txt`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| POL-02 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_021_child_rules.ui.txt`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| POL-03 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_021_child_rules.ui.txt`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| POL-04 | PARTIAL | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_021_child_rules.ui.txt`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| POL-05 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_021_child_rules.ui.txt`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| POL-06 | BLOCKED | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_021_child_rules.ui.txt`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| POL-07 | PASS | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_021_child_rules.ui.txt`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| POL-08 | PARTIAL | `evidence/lane4/L4_008_app_restrictions.ui.txt`<br>`evidence/lane4/L4_021_child_rules.ui.txt`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| LOC-01 | PASS | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-02 | PASS | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-03 | PARTIAL | `evidence/lane2/BG02_location_before_refresh.ui.txt`<br>`evidence/lane2/BG02_refresh_location_tap.txt`<br>`evidence/lane2/BG02_location_after_refresh.ui.txt`<br>`evidence/lane2/BG02_child_location_requests.txt` |
| LOC-04 | PASS | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-05 | PASS | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-06 | PASS | `evidence/lane2/BG02_parent_settings.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt` |
| LOC-07 | PASS | `evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt`<br>`evidence/lane2/BG02_safe_zones_after_cancel.ui.txt` |
| LOC-08 | PARTIAL | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-09 | BLOCKED | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-10 | BLOCKED | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-11 | PARTIAL | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-12 | PASS | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| LOC-13 | NOT IMPLEMENTED | `evidence/lane2/BG02_final_location_settled.ui.txt`<br>`evidence/lane2/BG02_history_7d_settled.ui.txt`<br>`evidence/lane2/BG02_safe_zones_loaded.ui.txt`<br>`evidence/lane2/BG02_zone_editor.ui.txt` |
| CAM-01 | PASS | `evidence/lane4/L4_032_cold_parent_waiting.ui.txt`<br>`evidence/lane4/L4_032_cold_child_result.ui.txt`<br>`evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json` |
| CAM-02 | PASS | `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`03_remote_access_results.md` |
| CAM-03 | BLOCKED | `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| CAM-04 | PARTIAL | `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| CAM-05 | NOT IMPLEMENTED | `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| CAM-06 | NOT IMPLEMENTED | `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| CAM-07 | FAIL | `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| AUD-01 | PASS | `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| AUD-02 | PARTIAL | `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| AUD-03 | PARTIAL | `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| AUD-04 | PARTIAL | `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| AUD-05 | NOT TESTED | `evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| AUD-06 | FAIL | `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| AUD-07 | NOT IMPLEMENTED | `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json`<br>`03_remote_access_results.md` |
| MIR-01 | NOT IMPLEMENTED | `03_remote_access_results.md`<br>`02_HAVEN_FEATURE_TO_PDF_MAPPING.md` |
| MIR-02 | NOT IMPLEMENTED | `03_remote_access_results.md`<br>`02_HAVEN_FEATURE_TO_PDF_MAPPING.md` |
| MIR-03 | NOT IMPLEMENTED | `03_remote_access_results.md`<br>`02_HAVEN_FEATURE_TO_PDF_MAPPING.md` |
| NTF-01 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`evidence/lane4/L4_030_child_settings_scrolled.ui.txt` |
| NTF-02 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`evidence/lane4/L4_030_child_settings_scrolled.ui.txt` |
| NTF-03 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`evidence/lane4/L4_030_child_settings_scrolled.ui.txt` |
| NTF-04 | PASS | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`evidence/lane4/L4_030_child_settings_scrolled.ui.txt` |
| SOC-01 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_030_child_settings_scrolled.ui.txt` |
| SOC-02 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_030_child_settings_scrolled.ui.txt` |
| SOC-03 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_030_child_settings_scrolled.ui.txt` |
| IMG-01 | NOT IMPLEMENTED | `03_remote_access_results.md`<br>`02_HAVEN_FEATURE_TO_PDF_MAPPING.md` |
| IMG-02 | PASS | `03_remote_access_results.md`<br>`02_HAVEN_FEATURE_TO_PDF_MAPPING.md` |
| CALL-01 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_021_child_rules.ui.txt` |
| CALL-02 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_021_child_rules.ui.txt` |
| WEB-01 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| WEB-02 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| WEB-03 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| WEB-04 | NOT IMPLEMENTED | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| WEB-05 | PASS | `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`<br>`evidence/lane4/L4_025_screen_time_policy.ui.txt` |
| ALT-01 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-02 | BLOCKED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-03 | BLOCKED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-04 | BLOCKED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-05 | BLOCKED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-06 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-07 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-08 | PARTIAL | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-09 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-10 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| ALT-11 | NOT IMPLEMENTED | `evidence/lane4/L4_014_alerts.ui.txt`<br>`evidence/lane4/L4_015_alerts_all.ui.txt`<br>`evidence/lane4/L4_013_child_requests.ui.txt`<br>`evidence/lane4/L4_026_family.ui.txt` |
| BG-01 | PASS | `evidence/02_background_location_permissions_results.md`<br>`evidence/lane2/BG01_summary.txt`<br>`evidence/lane2/BG06_child_monitor_summary.txt`<br>`evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` |
| BG-02 | PARTIAL | `evidence/02_background_location_permissions_results.md`<br>`evidence/lane2/BG01_summary.txt`<br>`evidence/lane2/BG06_child_monitor_summary.txt`<br>`evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` |
| BG-03 | PARTIAL | `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json` |
| BG-04 | PARTIAL | `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` |
| BG-05 | NOT IMPLEMENTED | `evidence/02_background_location_permissions_results.md`<br>`evidence/lane2/BG01_summary.txt`<br>`evidence/lane2/BG06_child_monitor_summary.txt`<br>`evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` |
| BG-06 | PARTIAL | `evidence/02_background_location_permissions_results.md`<br>`evidence/lane2/BG01_summary.txt`<br>`evidence/lane2/BG06_child_monitor_summary.txt`<br>`evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` |
| BG-07 | PARTIAL | `evidence/02_background_location_permissions_results.md`<br>`evidence/lane2/BG01_summary.txt`<br>`evidence/lane2/BG06_child_monitor_summary.txt`<br>`evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json`<br>`evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` |
| PRV-01 | PARTIAL | `evidence/lane4/L4_018_settings_bottom.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt`<br>`evidence/lane4/L4_027_switches_original.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`03_remote_access_results.md` |
| PRV-02 | PARTIAL | `evidence/lane4/L4_018_settings_bottom.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt`<br>`evidence/lane4/L4_027_switches_original.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`03_remote_access_results.md` |
| PRV-03 | PARTIAL | `evidence/lane4/L4_018_settings_bottom.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt`<br>`evidence/lane4/L4_027_switches_original.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`03_remote_access_results.md` |
| PRV-04 | PARTIAL | `evidence/lane4/L4_018_settings_bottom.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt`<br>`evidence/lane4/L4_027_switches_original.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`03_remote_access_results.md` |
| PRV-05 | PASS | `evidence/lane4/L4_018_settings_bottom.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt`<br>`evidence/lane4/L4_027_switches_original.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`03_remote_access_results.md` |
| PRV-06 | BLOCKED | `evidence/lane4/L4_018_settings_bottom.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt`<br>`evidence/lane4/L4_027_switches_original.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`03_remote_access_results.md` |
| PRV-07 | PASS | `evidence/lane4/L4_018_settings_bottom.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt`<br>`evidence/lane4/L4_027_switches_original.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`03_remote_access_results.md` |
| PRV-08 | PASS | `evidence/lane4/L4_018_settings_bottom.ui.txt`<br>`evidence/lane4/L4_019_retention.ui.txt`<br>`evidence/lane4/L4_027_switches_original.ui.txt`<br>`evidence/lane4/L4_028_switches_restored.ui.txt`<br>`03_remote_access_results.md` |
| FIN-01 | PARTIAL | `evidence/final_verification.json`<br>`evidence/evidence_reconciliation_summary.json`<br>`evidence/lane2/FINAL_AUDIT_child.json`<br>`evidence/lane2/FINAL_AUDIT_child_network_settings.txt`<br>`evidence/lane2/FINAL_AUDIT_child_connectivity.txt`<br>`evidence/lane2/FINAL_AUDIT_child_ping.txt` |
| FIN-02 | PASS | `evidence/final_verification.json`<br>`evidence/evidence_reconciliation_summary.json`<br>`evidence/lane2/FINAL_AUDIT_child.json`<br>`evidence/lane2/FINAL_AUDIT_child_network_settings.txt`<br>`evidence/lane2/FINAL_AUDIT_child_connectivity.txt`<br>`evidence/lane2/FINAL_AUDIT_child_ping.txt` |

## 4. Evidence handling

- Account identifiers, private display names, package identities, notification contents, network names, raw coordinates, credentials, tokens and device secrets are not intentionally retained.
- Video frame metrics were computed in memory; image bytes were discarded.
- Legacy timestamp placeholders are documented in lane validation records and are not reconstructed or presented as exact event times.
- The final reconciliation validates JSON, referenced outputs, output hashes, notification redaction and privacy patterns across all three lanes.
