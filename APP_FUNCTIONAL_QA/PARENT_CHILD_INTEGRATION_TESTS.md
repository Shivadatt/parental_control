# Parent–Child Integration Tests

| Test ID | App | Preconditions | Exact UI Steps | Expected Result | Actual Result | Status | Evidence |
|---|---|---|---|---|---|---|---|
| `INT-QA-01` | Both | Authenticated Parent & Child | Parent sends pairing request (`Child ID`/QR) -> Child approves -> registers device | Child links to Parent family & appears on Parent Dashboard | Blocked: requires authenticated accounts + dedicated Child device + `Pixel 9a` | **BLOCKED** | `BLOCKED_AND_NOT_TESTED.md` |
| `INT-QA-02` | Both | Paired Parent & Child | Parent updates App Restrictions / Daily Quota / Bedtime -> Child syncs & acknowledges | Child enforces/reflects policy and sends ack back to Parent | Blocked: requires authenticated paired accounts & policy mutation prohibited | **BLOCKED** | `BLOCKED_AND_NOT_TESTED.md` |
| `INT-QA-03` | Both | Paired Parent & Child | Parent checks Remote Assistance consent UI; Video disabled (`kVideoAssistanceEnabled=false`) | Audio reflects Child consent; Video UI remains gated/blocked (`RISK-01`/`VID-005`) | Blocked for live flow (signed out); Video capture/transmission prohibited | **BLOCKED** | `BLOCKED_AND_NOT_TESTED.md` |
| `INT-QA-04` | Both | Paired Parent & Child | Child location update / Safe Zone alert -> Parent Alerts feed & ack | Parent receives alert in Realtime and acknowledges | Blocked: requires authenticated paired accounts | **BLOCKED** | `BLOCKED_AND_NOT_TESTED.md` |
