#!/usr/bin/env python3
from __future__ import annotations

import json
import re
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
AUDIT = ROOT
EVIDENCE = ROOT / "evidence"
PLAN = ROOT / "03_COMPLETE_RUNTIME_TEST_CASES.md"
MATRIX = ROOT / "FINAL_FEATURE_MATRIX.json"

STATUS_ORDER = ["PASS", "PARTIAL", "FAIL", "BLOCKED", "NOT TESTED", "NOT IMPLEMENTED", "NOT APPLICABLE"]
GROUP_STATUSES = {
    "ENV": ["PASS", "PARTIAL", "PARTIAL", "PARTIAL"],
    "DASH": ["PASS", "PASS", "BLOCKED", "PASS"],
    "USG": ["PARTIAL", "PARTIAL", "PARTIAL", "PARTIAL", "NOT TESTED", "NOT IMPLEMENTED"],
    "APP": ["FAIL", "FAIL", "BLOCKED", "BLOCKED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "BLOCKED", "BLOCKED", "BLOCKED", "BLOCKED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "BLOCKED"],
    "POL": ["BLOCKED", "BLOCKED", "BLOCKED", "PARTIAL", "BLOCKED", "BLOCKED", "PASS", "PARTIAL"],
    "LOC": ["PASS", "PASS", "PARTIAL", "PASS", "PASS", "PASS", "PASS", "PARTIAL", "BLOCKED", "BLOCKED", "PARTIAL", "PASS", "NOT IMPLEMENTED"],
    "CAM": ["PASS", "PASS", "BLOCKED", "PARTIAL", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "FAIL"],
    "AUD": ["PASS", "PARTIAL", "PARTIAL", "PARTIAL", "NOT TESTED", "FAIL", "NOT IMPLEMENTED"],
    "MIR": ["NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED"],
    "NTF": ["NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "PASS"],
    "SOC": ["NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED"],
    "IMG": ["NOT IMPLEMENTED", "PASS"],
    "CALL": ["NOT IMPLEMENTED", "NOT IMPLEMENTED"],
    "WEB": ["NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "PASS"],
    "ALT": ["NOT IMPLEMENTED", "BLOCKED", "BLOCKED", "BLOCKED", "BLOCKED", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "PARTIAL", "NOT IMPLEMENTED", "NOT IMPLEMENTED", "NOT IMPLEMENTED"],
    "BG": ["PASS", "PARTIAL", "PARTIAL", "PARTIAL", "NOT IMPLEMENTED", "PARTIAL", "PARTIAL"],
    "PRV": ["PARTIAL", "PARTIAL", "PARTIAL", "PARTIAL", "PASS", "BLOCKED", "PASS", "PASS"],
    "FIN": ["PARTIAL", "PASS"],
}

REASONS = {
    "ENV": [
        "Both installed builds, serials, models, Android/API levels and app versions were read directly on the two devices.",
        "The existing family/Child/device relationship was visible at both ends; cryptographic pairing and re-pairing were not exercised.",
        "Network/power/background baselines were captured, but not every Realme autostart/keep-alive setting was exposed read-only.",
        "Principal permissions and capability gates were compared; Parent microphone remained unknown and MediaProjection absence was surface-confirmed only.",
    ],
    "DASH": [
        "Dashboard, Devices, Alerts, Settings, device details and Family navigation reached the actual HAVEN surfaces.",
        "Active/revoked records, heartbeat freshness, battery, policy version, enforcement and permission warnings were inspected.",
        "No approved reversible offline/error path was available; cached/offline behavior was not induced.",
        "Family owner/member/device and retention overview matched the existing relationship; no pairing or unlink action was used.",
    ],
    "USG": [
        "Daily totals and per-app durations rendered from Usage Access data, but no controlled foreground-use interval was executed.",
        "Last-7-day totals and period switching rendered; completeness was not independently reconstructed from raw events.",
        "Per-app rows and last-used values rendered, but the installed-app snapshot failure prevents a complete inventory-backed comparison.",
        "The UI exposed upload age; Refresh did not advance the upload timestamp or prove a newly completed usage upload.",
        "A controlled background usage upload was not observed; report rendering is not credited as upload proof.",
        "No per-app mobile-data usage report was found; foreground duration was not substituted for network-data usage.",
    ],
    "APP": [
        "Parent showed no installed-app snapshot because the Child upload was rejected wholesale: 343 installed, 341 accepted, 2 rejected.",
        "Inventory search/completeness could not be demonstrated without an accepted Parent snapshot; the producer/validator mismatch is BUG-002.",
        "Actual package suspension requires Device Owner, which is unavailable; no policy mutation was performed.",
        "Actual package restoration could not be tested without a managed blocked state and Device Owner.",
        "No shared selected-app combined allowance control or payload was found.",
        "No individual per-app minute budget was found; recurring schedules are not usage budgets.",
        "No existing named blocked rule or authorized reversible persistent schedule mutation was available.",
        "Overnight schedule semantics could not be exercised without a configured rule and safe restoration authorization.",
        "The Allowed-app picker refused selection because no snapshot existed; block-all mutation and Device Owner enforcement were unavailable.",
        "Immediate restriction latency could not be tested because actual suspension is unsupported without Device Owner.",
        "No Instant Block duration/expiry selector was found.",
        "No dedicated manual-off workflow was found; ordinary policy editing was not relabeled as Instant Block control.",
        "No new-install alert workflow was found and no install was performed to manufacture evidence.",
        "No automatic new-app blocking workflow was found; install-dependent execution was not authorized.",
        "Child Requests contains linking/assistance requests only; no restricted-app request or Parent review inbox exists.",
        "No location-based downtime workflow was found; physical movement and persistent policy mutation were not authorized.",
    ],
    "POL": [
        "Policy save/delivery required a persistent mutation for which exact restoration authorization was unavailable.",
        "Acknowledgement-versus-enforcement could not be exercised with a configured managed rule on this Device Admin-only device.",
        "Schedule-boundary enforcement could not be run without a configured rule and Device Owner.",
        "Bedtime controls and informational/unenforced wording were inspected, but no configured bedtime window was executed.",
        "Managed actual blocking is unavailable without Device Owner; stored policy flags were not credited as enforcement.",
        "Block-all exceptions could not be exercised without a snapshot, managed enforcement and authorized mutation.",
        "Parent and Child accurately warned that Device Admin-only devices cannot suspend apps and that a database flag does not block an app.",
        "Fail-closed capability warnings were visible, but conflicting 'Enforced on device' wording remains a semantic concern without a configured-rule run.",
    ],
    "LOC": [
        "Parent ultimately displayed a fresh Child-reported fix with recorded/received timestamps, accuracy and source.",
        "The old fix was explicitly marked stale and not current; the later fix was marked Recent.",
        "Refresh reloaded stored data and did not demonstrably request a new Android fix; later relaunch uploads cannot be attributed to Refresh.",
        "Timestamped accepted points rendered in order with visible gaps; provider requests alone were not treated as uploaded points.",
        "The 7-day view disclosed the 500-point cap and approximately 23-hour visible span accurately.",
        "The 7-day/500-point route-view limit was visibly distinguished from 30-day location and 90-day usage retention.",
        "Existing QA_Test_Zone_Live remained Active at 150 m; editor validation 50–5000 m and Cancel were verified without mutation.",
        "Stationary inputs were collected, but a complete first-sample geofence baseline-plus-alert sequence was not proven.",
        "No authorized safe physical outside-to-inside transition occurred; no mock location was used.",
        "No authorized safe physical inside-to-outside transition occurred; entry precondition also did not occur.",
        "Network accuracy ±100.0 m and stale/fresh labels were verified; natural boundary robustness was unavailable.",
        "Naturally observed stale/inaccurate state was disclosed truthfully without disabling location or network controls.",
        "No driving/speed/hard-braking/acceleration workflow was found on inspected HAVEN surfaces.",
    ],
    "CAM": [
        "Cold Parent request reached a background Child; explicit Accept then Join gated capture and no pre-consent camera activity occurred.",
        "Parent raw UI showed Video live and three in-memory frame samples were nonblack and varying; direct RTP and a staged scene change were unavailable.",
        "No approved reversible network interruption/recovery path was available.",
        "Child controls/service and Parent capture inactivity were verified; exact Android indicator and ongoing-notification wording were not fully captured.",
        "Only the front-camera path was found; no rear-camera switch exists.",
        "No rotate/full-screen/flashlight workflow was found.",
        "Audio-during-video content was unproven and Parent End released Child capture only after 52.624 seconds.",
    ],
    "AUD": [
        "Background request, explicit Accept/Join and no pre-consent microphone activation were demonstrated.",
        "Parent live/playback and Child recording were verified, but no harmless spoken phrase or direct inbound RTP counter was collected.",
        "Server/signalling/media states were compared, but direct sent/received RTP counters are unavailable in the release UI.",
        "Parent capture remained inactive and Child Stop controls existed; indicator/notification details remain incomplete.",
        "Stop sharing was executed independently for video, not for an audio-only session.",
        "Parent End released Child capture only after 51.051 seconds.",
        "No recording/save/manage workflow exists; runtime disclosure states that nothing is recorded.",
    ],
    "MIR": [
        "No screen-mirroring initiation control exists; camera video was not substituted.",
        "No HAVEN MediaProjection consent/token path was found.",
        "No mirrored-screen media/control/teardown workflow was found.",
    ],
    "NTF": [
        "No Child supported-app notification synchronization exists.",
        "No app-wise notification selection/mute workflow exists; Parent reminder switches are local only.",
        "No Child notification-content/preview synchronization exists; safety alerts were not treated as message sync.",
        "Notification-count claims were not substituted for HAVEN safety alerts; existing low-battery alerts and counts rendered correctly.",
    ],
    "SOC": [
        "No social keyword alert workflow exists.",
        "No App Detection/keyword management surface exists; package blocking is not social detection.",
        "No supported-social-app/version/language configuration exists.",
    ],
    "IMG": [
        "No Gallery/image-scanning workflow exists; camera permission was not treated as image detection.",
        "Disappearing/encrypted/cloud/live-feed exclusions are consistent with the confirmed absence of image scanning and the no-recording disclosure.",
    ],
    "CALL": [
        "No Calls/SMS monitoring workflow exists.",
        "No call-filter/screening workflow exists; package suspension is not call filtering.",
    ],
    "WEB": [
        "No website blacklist/whitelist workflow exists.",
        "No browsing URL/history workflow exists; foreground duration is not browsing history.",
        "No blocked-site alert workflow exists.",
        "No safe-search/AI-chat/website-time control workflow exists.",
        "The inspected product does not claim Browser/WebView/DNS coverage; absent workflows were not disguised as partial web filtering.",
    ],
    "ALT": [
        "No restricted-app extra-time/access request workflow exists.",
        "Existing low-battery alerts rendered, but no safe battery-depletion trigger was authorized or executed.",
        "No approved exact network interruption/restoration path was available.",
        "No safe physical geofence entry transition occurred.",
        "No safe physical geofence exit transition occurred.",
        "No blocked-app attempt alert can be generated on this unmanaged device and no such workflow was found.",
        "No new-install alert workflow exists and no install was performed.",
        "Alert load/filter/count behavior worked, but existing alerts were already acknowledged and acknowledgement mutation was prohibited.",
        "No permission/update alert generator was found; permission tiles and version display are status surfaces, not alerts.",
        "No app-update-required notice pipeline was found; version 1.0.0 display is not an update alert.",
        "No Family Chat, SOS or Focus Mode workflow exists.",
    ],
    "BG": [
        "With Child UI backgrounded, Guardian/Location services remained active and Parent heartbeat advanced without manual Refresh.",
        "Parent could read background telemetry and later fresh uploads resumed, but Refresh-to-new-fix was not demonstrated.",
        "Background request, consent, changing video and receive-only Parent behavior worked; Parent End teardown was delayed.",
        "Background request and audio live/playback state worked; audible content and prompt teardown were not proven.",
        "No screen-mirroring/MediaProjection workflow exists.",
        "Screen-off service survival, Parent heartbeat and provider activity were proven; accepted upload during the exact window was not.",
        "Normal relaunch restored activity/services and Parent heartbeat; secure-keyguard recovery was not agent-controlled and reboot/network interruption were not authorized.",
    ],
    "PRV": [
        "Visible Child identity, consent, session controls and no-recording disclosures were inspected; final Parent re-verification was unavailable after emulator shutdown.",
        "Principal permission states matched capability, but Parent microphone remained unknown in the final native snapshot.",
        "Existing authentication worked; password change and MFA enrollment were not exercised and no MFA flow was located.",
        "Read-only audit history and remote stop controls exist, but acknowledgement/export mutations were prohibited and Parent End teardown was delayed.",
        "Location 30-day and usage 90-day retention, sweep wording and audit retention were inspected without save or purge.",
        "Export/deletion controls and warnings were inspected only; raw JSON export, deletion and purge were prohibited.",
        "No recording/screen capture workflow exists and Parent capture remained inactive; media bytes were not retained.",
        "Device Admin/Owner, TURN, retention, export scope and privacy limitations were visibly disclosed without overstating support.",
    ],
    "FIN": [
        "Child final native/network state is clean; the Parent emulator shut down from disk-space pressure, so current Parent service/session state could not be re-verified.",
        "All 112 official IDs are reconciled once, lane aliases are excluded from totals, and evidence privacy/hash/JSON validation passes.",
    ],
}

EVIDENCE_BY_GROUP = {
    "ENV": ["evidence/lane2/BG_ENV_parent_identity.txt", "evidence/lane2/BG_ENV_child_identity.txt", "evidence/lane2/POST_BG06_parent.txt", "evidence/lane2/POST_BG06_child.txt", "evidence/lane4/L4_026_family.ui.txt"],
    "DASH": ["evidence/lane4/L4_002_dashboard.ui.txt", "evidence/lane4/L4_003_dashboard_refreshed.ui.txt", "evidence/lane4/L4_026_family.ui.txt", "evidence/lane2/BG02_device_detail.ui.txt"],
    "USG": ["evidence/lane4/L4_006_screen_time_settled.ui.txt", "evidence/lane4/L4_007_usage_today.ui.txt", "evidence/lane4/L4_007_usage_refreshed.ui.txt"],
    "APP": ["evidence/lane4/L4_008_app_restrictions.ui.txt", "evidence/lane4/L4_011_restrictions_bottom.ui.txt", "evidence/lane4/L4_012_allowed_picker.ui.txt", "evidence/lane4/L4_031_child_package_validation_summary.json"],
    "POL": ["evidence/lane4/L4_008_app_restrictions.ui.txt", "evidence/lane4/L4_021_child_rules.ui.txt", "evidence/lane4/L4_025_screen_time_policy.ui.txt"],
    "LOC": ["evidence/lane2/BG02_final_location_settled.ui.txt", "evidence/lane2/BG02_history_7d_settled.ui.txt", "evidence/lane2/BG02_safe_zones_loaded.ui.txt", "evidence/lane2/BG02_zone_editor.ui.txt"],
    "CAM": ["evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json", "evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json", "03_remote_access_results.md"],
    "AUD": ["evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json", "evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json", "03_remote_access_results.md"],
    "MIR": ["03_remote_access_results.md", "02_HAVEN_FEATURE_TO_PDF_MAPPING.md"],
    "NTF": ["evidence/lane4/L4_014_alerts.ui.txt", "evidence/lane4/L4_028_switches_restored.ui.txt", "evidence/lane4/L4_030_child_settings_scrolled.ui.txt"],
    "SOC": ["02_HAVEN_FEATURE_TO_PDF_MAPPING.md", "evidence/lane4/L4_030_child_settings_scrolled.ui.txt"],
    "IMG": ["03_remote_access_results.md", "02_HAVEN_FEATURE_TO_PDF_MAPPING.md"],
    "CALL": ["02_HAVEN_FEATURE_TO_PDF_MAPPING.md", "evidence/lane4/L4_021_child_rules.ui.txt"],
    "WEB": ["02_HAVEN_FEATURE_TO_PDF_MAPPING.md", "evidence/lane4/L4_025_screen_time_policy.ui.txt"],
    "ALT": ["evidence/lane4/L4_014_alerts.ui.txt", "evidence/lane4/L4_015_alerts_all.ui.txt", "evidence/lane4/L4_013_child_requests.ui.txt", "evidence/lane4/L4_026_family.ui.txt"],
    "BG": ["evidence/02_background_location_permissions_results.md", "evidence/lane2/BG01_summary.txt", "evidence/lane2/BG06_child_monitor_summary.txt", "evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json", "evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json"],
    "PRV": ["evidence/lane4/L4_018_settings_bottom.ui.txt", "evidence/lane4/L4_019_retention.ui.txt", "evidence/lane4/L4_027_switches_original.ui.txt", "evidence/lane4/L4_028_switches_restored.ui.txt", "03_remote_access_results.md"],
    "FIN": ["evidence/final_verification.json", "evidence/evidence_reconciliation_summary.json", "evidence/lane2/FINAL_AUDIT_child.json", "evidence/lane2/FINAL_AUDIT_child_network_settings.txt", "evidence/lane2/FINAL_AUDIT_child_connectivity.txt", "evidence/lane2/FINAL_AUDIT_child_ping.txt"],
}

EVIDENCE_OVERRIDES = {
    "ENV-02": ["evidence/lane2/BG02_device_detail.ui.txt", "evidence/lane2/BG02_child_final_visible.ui.txt", "evidence/lane4/L4_026_family.ui.txt"],
    "LOC-03": ["evidence/lane2/BG02_location_before_refresh.ui.txt", "evidence/lane2/BG02_refresh_location_tap.txt", "evidence/lane2/BG02_location_after_refresh.ui.txt", "evidence/lane2/BG02_child_location_requests.txt"],
    "LOC-06": ["evidence/lane2/BG02_parent_settings.ui.txt", "evidence/lane2/BG02_history_7d_settled.ui.txt", "evidence/lane4/L4_019_retention.ui.txt"],
    "LOC-07": ["evidence/lane2/BG02_safe_zones_loaded.ui.txt", "evidence/lane2/BG02_zone_editor.ui.txt", "evidence/lane2/BG02_safe_zones_after_cancel.ui.txt"],
    "APP-01": ["evidence/lane4/L4_011_restrictions_bottom.ui.txt", "evidence/lane4/L4_030_child_settings_scrolled.ui.txt", "evidence/lane4/L4_031_child_package_validation_summary.json"],
    "APP-02": ["evidence/lane4/L4_011_restrictions_bottom.ui.txt", "evidence/lane4/L4_012_allowed_picker.ui.txt", "evidence/lane4/L4_031_child_package_validation_summary.json"],
    "CAM-01": ["evidence/lane4/L4_032_cold_parent_waiting.ui.txt", "evidence/lane4/L4_032_cold_child_result.ui.txt", "evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json"],
    "CAM-02": ["evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json", "03_remote_access_results.md"],
    "AUD-01": ["evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json", "03_remote_access_results.md"],
    "AUD-02": ["evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json", "03_remote_access_results.md"],
    "AUD-05": ["evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json", "03_remote_access_results.md"],
    "BG-03": ["evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json", "evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json"],
    "BG-04": ["evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json"],
}

DEFECTS_BY_TEST = {
    "APP-01": ["BUG-002"], "APP-02": ["BUG-002"],
    "CAM-01": ["BUG-003"], "AUD-01": ["BUG-003"],
    "CAM-02": ["CONFIG-001"], "CAM-07": ["BUG-001"],
    "AUD-02": ["CONFIG-001"], "AUD-06": ["BUG-001"],
    "BG-03": ["BUG-001", "CONFIG-001"], "BG-04": ["BUG-001", "CONFIG-001"],
    "FIN-01": ["ENV-001"],
}


def now_iso() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")


def parse_plan() -> list[dict]:
    tests = []
    pattern = re.compile(r"^\| ((?:ENV|DASH|USG|APP|POL|LOC|CAM|AUD|MIR|NTF|SOC|IMG|CALL|WEB|ALT|BG|PRV|FIN)-\d{2}) \|")
    for line in PLAN.read_text(encoding="utf-8").splitlines():
        match = pattern.match(line)
        if not match:
            continue
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        test_id = cells[0]
        group, number = test_id.split("-")
        tests.append({
            "id": test_id,
            "group": group,
            "number": int(number),
            "pdf_reference": cells[1],
            "feature": cells[2],
            "title": cells[2].split(";", 1)[0].strip(),
            "source_anchors": sorted(set(re.findall(r"C\d{2}", cells[2]))),
            "parent_steps": cells[3],
            "child_steps": cells[4],
            "preconditions": cells[5],
            "permissions": cells[6],
            "expected": cells[7],
            "evidence_needed": cells[8],
            "safety": cells[9],
            "testability": cells[10],
        })
    return tests


def build_tests() -> list[dict]:
    parsed = parse_plan()
    expected_ids = [f"{group}-{number:02d}" for group, statuses in GROUP_STATUSES.items() for number in range(1, len(statuses) + 1)]
    actual_ids = [test["id"] for test in parsed]
    if actual_ids != expected_ids:
        raise RuntimeError(f"Official test inventory mismatch: expected {len(expected_ids)}, parsed {len(actual_ids)}")
    tests = []
    for test in parsed:
        group = test["group"]
        index = test["number"] - 1
        test["status"] = GROUP_STATUSES[group][index]
        test["runtime_basis"] = REASONS[group][index]
        test["evidence"] = EVIDENCE_OVERRIDES.get(test["id"], EVIDENCE_BY_GROUP[group])
        test["defects"] = DEFECTS_BY_TEST.get(test["id"], [])
        tests.append(test)
    return tests


def validate_evidence(tests: list[dict]) -> None:
    missing = sorted({path for test in tests for path in test["evidence"] if not (AUDIT / path).is_file()})
    if missing:
        raise RuntimeError("Missing evidence paths: " + ", ".join(missing))


def summary_counts(tests: list[dict]) -> dict:
    counts = Counter(test["status"] for test in tests)
    return {status: counts.get(status, 0) for status in STATUS_ORDER}


def group_counts(tests: list[dict]) -> dict:
    result = {}
    for group in GROUP_STATUSES:
        rows = [test for test in tests if test["group"] == group]
        counts = Counter(test["status"] for test in rows)
        result[group] = {"total": len(rows), **{status: counts.get(status, 0) for status in STATUS_ORDER}}
    return result


def write_matrix(tests: list[dict]) -> None:
    reconciliation = json.loads((EVIDENCE / "evidence_reconciliation_summary.json").read_text(encoding="utf-8"))
    final_verification = json.loads((EVIDENCE / "final_verification.json").read_text(encoding="utf-8"))
    payload = {
        "schema_version": 1,
        "generated_at": now_iso(),
        "audit": "HAVEN PDF-based complete real-time two-device functional audit",
        "repository": "D:\\parentcontrol_app",
        "runtime_dates": ["2026-11-26", "2026-11-27"],
        "benchmark": "AirDroid_Parental_Control_Complete_Feature_Guide_Hinglish.pdf",
        "pdf_requirement_count": 104,
        "source_mapping_counts": {"implemented_in_source_only": 29, "partial_or_ambiguous": 32, "not_located": 38, "reference_or_scope_rule": 5},
        "official_test_count": len(tests),
        "status_counts": summary_counts(tests),
        "group_counts": group_counts(tests),
        "devices": {
            "parent": {"serial": "emulator-5554", "model": "sdk_gphone64_x86_64", "android_api": "17/37", "package": "com.parentcontrol.parent_control", "version": "1.0.0 (1)", "final_availability": "offline after disk-space emulator shutdown"},
            "child": {"serial": "5HXWRGQ4IFU8WS4T", "model": "RMX2161", "android_api": "12/31", "package": "com.parentcontrol.parent_control", "version": "1.0.0 (1)", "final_state": "Launcher foreground; Guardian/Location services only; camera/recording/playback inactive; validated network"},
        },
        "confirmed_defects": [
            {"id": "BUG-001", "severity": "High", "title": "Delayed Child capture release after Parent End", "measured_seconds": {"video": 52.624, "audio": 51.051}},
            {"id": "BUG-002", "severity": "High", "title": "Installed-app snapshot rejected wholesale by package-name validation", "observed": {"installed": 343, "accepted": 341, "rejected": 2}},
            {"id": "BUG-003", "severity": "Medium", "title": "Same-process remote assistance can retain a stale revoked device target"},
        ],
        "configuration_and_environment_gaps": [
            {"id": "CONFIG-001", "classification": "configuration gap", "title": "No TURN relay configured"},
            {"id": "LIMIT-001", "classification": "capability limit", "title": "Device Admin only; Device Owner unavailable"},
            {"id": "ENV-001", "classification": "final verification limitation", "title": "Parent emulator offline after disk-space shutdown"},
        ],
        "evidence_validation": {
            "generated_at": reconciliation["generated_at"],
            "status": reconciliation["status"],
            "lanes": {lane: reconciliation[f"{lane}_validation"]["status"] for lane in ("lane2", "lane3", "lane4")},
            "privacy_findings": sum(len(reconciliation[f"{lane}_validation"]["privacy_findings"]) for lane in ("lane2", "lane3", "lane4")),
            "hash_mismatches": sum(len(reconciliation[f"{lane}_validation"]["hash_mismatches"]) for lane in ("lane2", "lane3", "lane4")),
        },
        "final_verification": final_verification,
        "tests": tests,
    }
    MATRIX.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")


def md_escape(value: str) -> str:
    return value.replace("|", "\\|").replace("\n", " ")


def write_execution_results(tests: list[dict]) -> None:
    counts = summary_counts(tests)
    lines = [
        "# Complete Runtime Test Execution Results",
        "",
        "**Execution dates:** 2026-11-26 through 2026-11-27  ",
        "**Official cases:** 112; lane aliases are coverage groupings and are not counted again.  ",
        "**Method:** real Parent/Child runtime evidence first; source mapping only supports absence and root-cause analysis.  ",
        "**Remediation:** none.",
        "",
        "## 1. Final status accounting",
        "",
        "| Status | Count |",
        "|---|---:|",
    ]
    lines.extend(f"| {status} | {counts[status]} |" for status in STATUS_ORDER)
    lines.extend(["| **Total** | **112** |", "", "## 2. Status by group", "", "| Group | Total | PASS | PARTIAL | FAIL | BLOCKED | NOT TESTED | NOT IMPLEMENTED |", "|---|---:|---:|---:|---:|---:|---:|---:|"])
    for group, data in group_counts(tests).items():
        lines.append(f"| {group} | {data['total']} | {data['PASS']} | {data['PARTIAL']} | {data['FAIL']} | {data['BLOCKED']} | {data['NOT TESTED']} | {data['NOT IMPLEMENTED']} |")
    lines.extend([
        "",
        "## 3. Complete official-case results",
        "",
        "| Test | Feature | Status | Runtime basis | Principal evidence |",
        "|---|---|---|---|---|",
    ])
    for test in tests:
        evidence = ", ".join(f"`{path}`" for path in test["evidence"])
        lines.append(f"| {test['id']} | {md_escape(test['title'])} | **{test['status']}** | {md_escape(test['runtime_basis'])} | {evidence} |")
    lines.extend([
        "",
        "## 4. Interpretation rules",
        "",
        "- `PASS` required the expected runtime behavior and the necessary Parent/Child evidence; source presence, API rows, service existence and acknowledgements were not sufficient.",
        "- `PARTIAL` records material behavior that worked together with an unverified or failed element; it is not a weakened pass.",
        "- `FAIL` is reserved for observed contradictory behavior: APP-01/APP-02 snapshot failure, CAM-07 delayed video teardown and AUD-06 delayed audio teardown.",
        "- `BLOCKED` identifies unavailable capability, authorization, safe physical conditions or final device access; it does not imply implementation absence.",
        "- `NOT TESTED` identifies a scenario not independently executed: controlled background usage upload and audio-only Child Stop sharing.",
        "- `NOT IMPLEMENTED` required runtime/surface confirmation in addition to the source mapping; missing privileged permission alone was not used to declare absence.",
        "- `NOT APPLICABLE` count is zero.",
        "",
        "## 5. Supersession and final verification",
        "",
        "This report supersedes the planning baseline of 112 `NOT TESTED` rows and the historical gate-timeout lane reports. The latest remote-media results supersede the earlier request-delivery FAIL. Final Child native/network state is clean; current Parent state could not be re-verified because the emulator shut down after disk-space pressure, so FIN-01 is PARTIAL rather than PASS.",
        "",
        "See `FINAL_FEATURE_MATRIX.json` for the machine-readable equivalent and `06_PARENT_CHILD_EVIDENCE_INDEX.md` for evidence navigation.",
    ])
    (ROOT / "04_RUNTIME_TEST_EXECUTION_RESULTS.md").write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


def write_evidence_index(tests: list[dict]) -> None:
    lines = [
        "# Parent/Child Evidence Index",
        "",
        "**Purpose:** navigate from each official test to sanitized runtime evidence without counting lane aliases as extra tests.  ",
        "**Privacy/integrity status:** PASS for lane 2, lane 3 and lane 4 at the reconciliation timestamp recorded in `evidence/evidence_reconciliation_summary.json`.",
        "",
        "## 1. Evidence lanes",
        "",
        "| Lane | Scope | Authoritative synthesis | Validation record |",
        "|---|---|---|---|",
        "| lane2 | Environment, permissions, location, geofence, background operation/recovery | `evidence/02_background_location_permissions_results.md` | `evidence/lane2/BG02_final_evidence_validation.json` |",
        "| lane3 | Consented camera/audio, Parent receive-only behavior, Stop sharing and Parent End | `03_remote_access_results.md` | `evidence/lane3/L4_MEDIA_final_evidence_validation.json` |",
        "| lane4 | Parent features, Child settings/rules, package validation, request cancel/stale target | `evidence/04_parent_features_results.md` | `evidence/lane4/L4_final_evidence_validation.json` |",
        "",
        "## 2. High-value two-device artifacts",
        "",
        "| Evidence | Parent side | Child side | What it establishes |",
        "|---|---|---|---|",
        "| `evidence/lane3/L4_MEDIA_VIDEO_FRAME_VERIFIED2_summary.json` | Live label, receive-only capture state, nonblack/varying frame metrics | Consent/Join and active camera state | Actual changing Parent-rendered video, not just signalling |",
        "| `evidence/lane3/L4_MEDIA_AUDIO_VERIFIED_summary.json` | Live/playback state and inactive Parent capture | Recording/service active after Join | Audio receive-path state; audible phrase/RTP remains unproven |",
        "| `evidence/lane3/L4_MEDIA_VIDEO_STOP_VERIFIED_summary.json` | End/terminal progression | Stop sharing clean in 1.759 s | Child-controlled stop path |",
        "| `evidence/lane4/L4_032_cold_parent_waiting.ui.txt` + `L4_032_cold_child_result.ui.txt` | Pending request | Background pending request and Review control | Active cold-start request delivery |",
        "| `evidence/lane4/L4_031_child_package_validation_summary.json` | No snapshot displayed | 343 installed / 341 accepted / 2 rejected, identities not retained | BUG-002 producer/validator mismatch |",
        "| `evidence/lane2/BG01_summary.txt` | Heartbeat advanced | Background Guardian/Location services | Background telemetry |",
        "| `evidence/lane2/BG06_child_monitor_summary.txt` | Parent heartbeat during screen-off window | Screen-off services/provider activity, no capture | Background operation without overstating upload proof |",
        "| `evidence/lane2/FINAL_AUDIT_child.json` + network artifacts | Parent unavailable at final check | Launcher, Guardian/Location only, no camera/audio capture, validated network | Final Child safety state |",
        "",
        "## 3. Official test-to-evidence map",
        "",
        "| Test | Status | Evidence paths |",
        "|---|---|---|",
    ]
    for test in tests:
        paths = "<br>".join(f"`{path}`" for path in test["evidence"])
        lines.append(f"| {test['id']} | {test['status']} | {paths} |")
    lines.extend([
        "",
        "## 4. Evidence handling",
        "",
        "- Account identifiers, private display names, package identities, notification contents, network names, raw coordinates, credentials, tokens and device secrets are not intentionally retained.",
        "- Video frame metrics were computed in memory; image bytes were discarded.",
        "- Legacy timestamp placeholders are documented in lane validation records and are not reconstructed or presented as exact event times.",
        "- The final reconciliation validates JSON, referenced outputs, output hashes, notification redaction and privacy patterns across all three lanes.",
    ])
    (ROOT / "06_PARENT_CHILD_EVIDENCE_INDEX.md").write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


def write_gaps(tests: list[dict]) -> None:
    lines = [
        "# Blocked, Not Tested and Missing Features",
        "",
        "This register separates unavailable test conditions from confirmed absence. Counts reconcile to `04_RUNTIME_TEST_EXECUTION_RESULTS.md` and `FINAL_FEATURE_MATRIX.json`.",
        "",
        "## 1. Blocked cases",
        "",
        "| Test | Feature | Blocking condition |",
        "|---|---|---|",
    ]
    for test in tests:
        if test["status"] == "BLOCKED":
            lines.append(f"| {test['id']} | {md_escape(test['title'])} | {md_escape(test['runtime_basis'])} |")
    lines.extend(["", "## 2. Not tested", "", "| Test | Feature | Why not independently executed |", "|---|---|---|"])
    for test in tests:
        if test["status"] == "NOT TESTED":
            lines.append(f"| {test['id']} | {md_escape(test['title'])} | {md_escape(test['runtime_basis'])} |")
    lines.extend(["", "## 3. Confirmed missing workflow families", "", "| Test | Feature | Runtime/source confirmation |", "|---|---|---|"])
    for test in tests:
        if test["status"] == "NOT IMPLEMENTED":
            lines.append(f"| {test['id']} | {md_escape(test['title'])} | {md_escape(test['runtime_basis'])} |")
    lines.extend([
        "",
        "## 4. Capability and configuration limits, not automatic defects",
        "",
        "- **Device Owner unavailable:** the Child has Device Admin only. Package suspension, quota blocking, bedtime enforcement and block-all behavior cannot be claimed on this device.",
        "- **No TURN relay:** both media sessions displayed `Relay not configured`. Media worked on the tested network; restrictive-network/carrier-NAT reliability was not tested.",
        "- **Parent emulator final availability:** the emulator shut down after disk-space pressure. The latest completed media run was clean, but FIN-01 remains PARTIAL because current Parent state was not re-verified.",
        "- **Secure keyguard:** visible Child recovery was not agent-controlled; no PIN/face-unlock bypass was attempted.",
        "- **Physical movement and battery/network manipulation:** no mock location, boundary crossing, battery drain or network interruption was used to manufacture evidence.",
        "",
        "## 5. Evidence gaps retained as gaps",
        "",
        "- No direct inbound RTP counters, deliberate camera scene change or harmless spoken audio phrase.",
        "- No independently executed audio-only Child Stop sharing case.",
        "- No controlled background usage upload.",
        "- No complete geofence first-sample/boundary-transition sequence.",
        "- No reboot recovery or approved network interruption/recovery run.",
        "- No exact Android media-indicator/ongoing-notification wording capture.",
        "- No password-change or MFA enrollment exercise.",
    ])
    (ROOT / "08_BLOCKED_NOT_TESTED_AND_MISSING_FEATURES.md").write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


def update_plan(tests: list[dict]) -> None:
    statuses = {test["id"]: test["status"] for test in tests}
    text = PLAN.read_text(encoding="utf-8")
    counts = summary_counts(tests)
    text = re.sub(
        r"^\*\*Current state:\*\*.*$",
        "**Execution state:** final results are recorded in `04_RUNTIME_TEST_EXECUTION_RESULTS.md` and `FINAL_FEATURE_MATRIX.json`; the original planning baseline was 112 `NOT TESTED`.",
        text,
        count=1,
        flags=re.M,
    )
    text = re.sub(r"^\*\*Final accounting:\*\*.*\n?", "", text, flags=re.M)
    source_warning = "**Source warning:** all HAVEN mappings are supplementary source pointers, never runtime proof. Exact anchors are in `02_HAVEN_FEATURE_TO_PDF_MAPPING.md`."
    text = re.sub(r"^\*\*Source warning:\*\*.*$", source_warning, text, count=1, flags=re.M)
    text = text.replace(
        source_warning,
        source_warning + "\n**Final accounting:** " + ", ".join(f"{status} {counts[status]}" for status in STATUS_ORDER) + "; total 112.",
    )
    pattern = re.compile(r"^\| ((?:ENV|DASH|USG|APP|POL|LOC|CAM|AUD|MIR|NTF|SOC|IMG|CALL|WEB|ALT|BG|PRV|FIN)-\d{2}) \|")
    output = []
    for line in text.splitlines():
        match = pattern.match(line)
        if match:
            cells = line.split("|")
            cells[-2] = f" {statuses[match.group(1)]} "
            line = "|".join(cells)
        output.append(line)
    PLAN.write_text("\n".join(output) + "\n", encoding="utf-8", newline="\n")


def main() -> int:
    tests = build_tests()
    validate_evidence(tests)
    counts = summary_counts(tests)
    expected = {"PASS": 23, "PARTIAL": 27, "FAIL": 4, "BLOCKED": 21, "NOT TESTED": 2, "NOT IMPLEMENTED": 35, "NOT APPLICABLE": 0}
    if counts != expected:
        raise RuntimeError(f"Unexpected final counts: {counts}")
    write_matrix(tests)
    write_execution_results(tests)
    write_evidence_index(tests)
    write_gaps(tests)
    update_plan(tests)
    print(json.dumps({"status": "PASS", "official_tests": len(tests), "counts": counts}, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
