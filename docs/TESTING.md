# Testing

> Source: [PLAN.md §12](PLAN.md#12-testy-akceptacyjne-z-pdf-i-jak-je-zaliczyć) (acceptance tests) and [§17](PLAN.md#17-macierz-urządzeń-testingmd--do-uzupełnienia-realnymi-danymi) (device matrix). SIMULATION ONLY: every patient, account and tag is fictional.

This file is the record of what was tested, on which devices, with what result and proof. Results are filled in during the team run of the 8 acceptance tests (#52). Until then a result is ☐, and a test that cannot run yet says what it is waiting for.

**Legend:** ✅ passed · ❌ failed (link the bug issue) · ☐ not run yet · — not applicable

## Where we are (9 Dec 2026)

| Area | State | Blocks tests |
|---|---|---|
| App | Full app on the Supabase cloud project (#105): Supabase Auth sign-in + profile, reads under RLS, writes only through the RPCs, PT409 conflict screen, timeout with the same `client_request_id`. Without `app/.env.json` it falls back to bundled sample data. | — |
| Schema and RPCs | In the cloud project: `0001_schema.sql`–`0005_admin_roles.sql` (role checks, PT401/403/404/409/422, idempotency, admin role change). | — |
| RLS | `0002_rls.sql` in the cloud: signed-in staff read the 5 tables, nobody writes directly (`42501`), history is append-only. | — |
| Realtime | `0004_realtime.sql` + profiles in `0005`; the app refetches on every change and after a reconnect. | — |
| Hospital data | Seed loaded in the cloud (#112): 12 wards, 30 patients with history. Print matching cards with `tools/generate_tags`. Test accounts `nurse1/2`, `doctor1/2`, `admin` with home wards, password in the [README](../README.md#testing-on-phones). | — |
| Offline cache | Drift on the device (#48): offline after a restart shows the last synced state with its time. Device network loss switches to offline immediately (#49). | — |
| Concurrency script | `tools/concurrency_test/concurrency_test.py` (#51): nurse login, N parallel calls, checks 1 success / N−1 × PT409 / +1 history row. | — |
| iOS NFC | Needs a paid Apple Developer account for the NFC capability ([BACKEND.md](BACKEND.md#ios-nfc-entitlement-issue-11)). Free Apple ID: remove the capability locally and test with QR. | 1, 6 on iPhone |

Every flow (scan, transfer, status, offline, conflict, live updates) is wired to the backend and the cloud has data: all 8 tests can be run on phones now. Test 5 already passed, see below.

## Device matrix

Fill in one row per phone used in #52. **Build** = the commit SHA of `main` that was installed.

| Device (model) | OS version | Build | NFC | QR | Realtime | Offline | Conflicts | Notes |
|---|---|---|---|---|---|---|---|---|
| iPhone ______ (XS or newer) | iOS __ | `_______` | ☐ | ☐ | ☐ | ☐ | ☐ | system NFC sheet |
| Android with NFC ______ | Android __ | `_______` | ☐ | ☐ | ☐ | ☐ | ☐ | reader mode |
| Android without NFC / NFC off ______ | Android __ | `_______` | fallback ☐ | ☐ | — | — | — | test 6 |

## Running on a physical device

Android:

```bash
cd app
flutter devices
flutter run -d <phone-id>
```

Phone: Developer options → USB debugging. NFC: Settings → Connected devices → NFC on.

iOS (Mac with Xcode only):

```bash
cd app
flutter run -d <iphone-id>
```

First set up signing in Xcode once, see [BACKEND.md → iOS: NFC entitlement](BACKEND.md#ios-nfc-entitlement-issue-11). On the iPhone: Settings → Privacy → Developer Mode → on. On first launch: Settings → General → VPN & Device Management → trust the certificate.

NFC tags: NTAG213 with one NDEF **Text** record holding only the ID, e.g. `HPT-7K3M9QX2`. Print the cards and the test tags with [`tools/generate_tags`](../tools/generate_tags/README.md); encode with NFC Tools. The same tag must show the same payload on both phones.

## Acceptance tests

Accounts: `nurse1`, `nurse2`, `doctor1`, `doctor2` `@wardline.test` ([BACKEND.md → test accounts](BACKEND.md#konta-testowe-18)). Passwords are in the team password manager, never in the repo. Save every proof (screen recording, screenshot, terminal log) in the team drive and link it in the **Proof** column.

### Results

| # | Test | iOS | Android | Proof | Bugs |
|---|---|---|---|---|---|
| 1 | Sign in + the same patient via NFC and QR | ☐ | ☐ | | |
| 2 | Transfer as Nurse, change visible on the second device | ☐ | ☐ | | |
| 3 | History entry: from, to, server time, actor | ☐ | ☐ | | |
| 4 | Status change as Doctor | ☐ | ☐ | | |
| 5 | Backend refuses unauthorized changes (UI bypass) | — | — | ✅ 5/5 PASS on the cloud, 9 Dec 2026 ([log](#how-to-run-each-test), test 5) | |
| 6 | Unknown ID, cancelled scan, no NFC, camera denied | ☐ | ☐ | | |
| 7 | Offline: banner, cache, writes blocked | ☐ | ☐ | | |
| 8 | Repeated send and parallel transfers | ☐ | ☐ | | |

### How to run each test

**1. Sign in + the same patient via NFC and QR.** Phone: iPhone and Android.
1. Sign in as `nurse1`.
2. Scan → hold the wristband tag of a printed card → **Patient identified**, quick summary sheet. Note the name and `HPT-…` ID. Close the sheet.
3. Scan → **QR code** → scan the QR on the same card.
4. Expected: the same patient and ID, and **nothing was written** (scanning only opens the record; the patient's history has no new entry).
Proof: screen recording.

**2. Transfer as Nurse, change visible on the second device.**
1. iPhone `nurse1`, Android `doctor1`, both on the dashboard.
2. iPhone: open a patient → **Transfer patient** → choose a department → **Confirm transfer**.
3. Expected on the iPhone: spinner, then the checkmark only after the server answered, then the new location.
4. Expected on the Android within a few seconds, without refreshing: the dashboard KPI "Transfers today" counts up, the patient row is highlighted in Patients with the new department, the dot moves on the map. (A doctor's dashboard feed lists status changes, so the transfer is not in it; a second nurse would see it in "Recent transfers".)
Proof: one recording showing both phones.

**3. History entry: from, to, server time, actor.**
1. After test 2, open the same patient → History.
2. Expected: the newest entry is "Transferred", `From → To`, the time, and the nurse's initials and role. Tap it: details show From, To, Identified by, Server confirmed (hh:mm:ss).
3. SQL in the Supabase SQL editor (proof that time and actor come from the server):
   ```sql
   select from_location, to_location, created_at, updated_by, identified_by
   from location_history order by created_at desc limit 1;
   ```
Proof: screenshot of the timeline + screenshot of the query result.

**4. Status change as Doctor.**
1. Android `doctor1`: open a patient → **Change status** → **Ready for Discharge** → **Save status**.
2. Expected: the status chip changes, the location stays the same, toast "Status updated · Ready for Discharge · location unchanged", a new "Status changed" entry. The iPhone shows the new status.
3. SQL: `select from_status, to_status, changed_by, created_at from status_history order by created_at desc limit 1;`
Proof: recording + query result.

**5. Backend refuses unauthorized changes (UI bypass).** Terminal only, no app.

```bash
bash tools/bypass_ui_test/bypass_ui.sh
```

Five requests that skip the app: a nurse calls `set_patient_status` (→ `PT403`), a nurse `PATCH`es `patients` directly (→ `42501` permission denied), the RPC and a table read with the anon key only (→ 401), and a request with no API key (→ 401). Configuration, the same commands by hand and the expected bodies: [PERMISSIONS.md](PERMISSIONS.md#bypass-ui-test-acceptance-test-5). Every request is refused, so nothing changes.

The same rules run in CI as pgTAP (`0002_rls_test.sql`, `0003_set_patient_status_roles_test.sql`, `0004_rls_and_rpc_test.sql`). Proof: terminal log.

<details><summary>Run on the cloud project, 9 Dec 2026: 5/5 PASS</summary>

```
== 1. A nurse changes a status through the RPC -> PT403
HTTP 403  {"code":"PT403","details":null,"hint":"Only doctors can change a patient's status.","message":"FORBIDDEN"}
PASS: HTTP 403, PT403 FORBIDDEN
== 2. A nurse writes the patients table directly (PATCH, no RPC) -> permission denied
HTTP 403  {"code":"42501","details":null,"hint":"Grant the required privileges to the current role with: GRANT UPDATE ON public.patients TO authenticated;","message":"permission denied for table patients"}
PASS: HTTP 403, 42501 permission denied for table patients
== 3. No user token (anon key only) calls the RPC -> 401
HTTP 401  {"code":"42501","details":null,"hint":null,"message":"permission denied for function set_patient_status"}
PASS: HTTP 401, 42501 permission denied for function set_patient_status
== 4. No user token reads patients -> 401
HTTP 401  {"code":"42501","details":null,"hint":"Grant the required privileges to the current role with: GRANT SELECT ON public.patients TO anon;","message":"permission denied for table patients"}
PASS: HTTP 401, 42501 permission denied for table patients
== 5. No API key at all -> 401
HTTP 401  {"message":"No API key found in request","hint":"No `apikey` request header or url param was found."}
PASS: HTTP 401, No API key found in request
RESULT: all 5 checks passed. The database refused every change the UI hides.
```

</details>

**6. Unknown ID, cancelled scan, no NFC, camera denied.** Use the test tags from `tools/generate_tags` (end of `qr_sheet.pdf`).

| Case | Steps | Expected |
|---|---|---|
| Unknown ID | scan the `HPT-ZZZZZZZZ` tag | "HPT-ZZZZZZZZ isn't registered", no record opened |
| Wrong format | scan the `HELLO` tag / QR | "This tag doesn't contain a Wardline patient ID" |
| Empty tag / URL tag | scan them | the same "doesn't contain a Wardline patient ID" |
| Cancelled (iOS) | Start scanning → Cancel in the system sheet | quiet return, no message |
| No NFC | NFC off on Android (or a phone without NFC) | "NFC isn't available on this device", switches to QR after 2 s; Android offers **Open NFC settings** |
| Camera denied | deny camera access, open QR | "Camera access is off" with **Open Settings** and **Use NFC instead** |

Proof: recording per platform.

**7. Offline: banner, cache, writes blocked.**
1. Open the Patients list and a patient (so they are cached), then turn on airplane mode.
2. Expected: "You're offline" banner with the sync time, cached data still shown with the cache badge, and every write action replaced by "Changes need a connection" (no greyed-out buttons, nothing queued).
3. Open a patient that was never loaded → "Connect to load".
4. Turn airplane mode off → "Back online · synced hh:mm" and fresh data.
Proof: recording.

**8. Repeated send and parallel transfers.**
1. Triple-tap **Confirm transfer** quickly → exactly one transfer: `select count(*) from location_history where client_request_id = '<id>';` → 1.
2. iPhone `nurse1` and Android `nurse2` open the same patient, choose different departments and confirm at the same time → one sees the checkmark, the other the conflict screen ("Refresh and choose again"), never an automatic retry.
3. `python3 tools/concurrency_test/concurrency_test.py --calls 50 --rounds 3 --log concurrency.json` → every round: exactly 1 success, 49 × PT409, +1 history row ([README](../tools/concurrency_test/README.md)).
Proof: recording of step 2, query result of step 1, script log of step 3.

## Automated tests

| Suite | Command | Where | What it covers |
|---|---|---|---|
| Dart unit + widget | `cd app && flutter test` | local, CI `analyze-test` | patient code parser, KPI and feed logic, every screen's states (loading, empty, error, offline), role-based actions, scan never writes, conflict and timeout flows, text scale 2.0, reduced motion |
| Golden images | part of `flutter test` | **CI only** (`ubuntu-latest`) | pixel snapshots of widgets and screens; they were generated on Linux and fail on Windows and macOS because fonts render differently, so run them in CI or regenerate on Linux |
| pgTAP | `supabase test db` | local with Docker, CI `supabase-db-test` | schema, `patient_code` CHECK, RPC privileges (`0001_schema_test.sql`); read policies and no direct writes (`0002_rls_test.sql`), append-only history (`0002_history_append_only_test.sql`), only a doctor changes status (`0003_set_patient_status_roles_test.sql`), RLS + RPC idempotency and PT409 (`0004_rls_and_rpc_test.sql`), Realtime publication (`0004_realtime_test.sql`) |
| Python | `python -m unittest discover tools/generate_tags` | local | tag CSV and QR sheet generator |
| Concurrency | `python3 tools/concurrency_test/concurrency_test.py` | against the cloud, demo day | 50 parallel `transfer_patient` → 1 success, 49 × PT409, +1 history row (test 8) |
| Python (concurrency) | `python3 -m unittest discover -s tools/concurrency_test` | local | the script's counting and pass/fail logic, incl. a lost-update fake |

## Known limitations

Written to be honest, not to look good. Update it after #52.

- **No automatic positioning.** The system knows only transfers that a nurse confirmed. A patient who walks to another ward without a scan is still shown in the old one.
- **Realtime does not replay missed events.** After a reconnect the app refetches everything; changes made while offline are seen only after that refetch.
- **One version for location and status.** A doctor's status change and a nurse's transfer of the same patient at the same moment conflict even though they touch different fields (PLAN §5.3 decision: simpler and safe, sometimes a false conflict).
- **iOS NFC uses the system sheet.** The app can't show its own UI while the iPhone is reading, and NFC needs a paid Apple Developer account.
- **Offline is read-only.** Nothing is queued; every change needs a connection (by design).
- **Offline cache lives in memory.** Data stays on screen while the connection drops, but a restart without a connection lands on the sign-in screen until the Drift cache (#48). Results above are only valid for the build named in the device matrix.
- **Golden tests are Linux-only** (see Automated tests).
- **Timeline entries from earlier days show only the time** (e.g. "15:20" for yesterday). Known, to be fixed together with a golden refresh.
- **Sign-in has two messages only:** wrong credentials (also for an account without a staff profile) and "You're offline" for every other failure (no connection, server error).
