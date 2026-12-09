# Wardline

*Hospital Patient Tracking System*

[![CI](https://github.com/NikodemJachec99/Wardline/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/NikodemJachec99/Wardline/actions/workflows/ci.yml)

Mobile app for hospital staff: scan a patient wristband (NFC or QR) to open the record, let a nurse confirm a ward transfer and a doctor change the status, and see every change live on a second device.

> **SIMULATION ONLY — fictional data.** No real patient data, ever. No secrets in this repository.

## Stack

| Layer | Tech |
|---|---|
| App | Flutter + Dart, Riverpod, go_router; offline cache with Drift (SQLite) is in progress (#48) |
| Backend | Supabase: Postgres, Auth, RLS, RPC, Realtime |
| Identification | `nfc_manager` (NTAG213, NDEF Text), `mobile_scanner` (QR) |
| CI | GitHub Actions: analyze, tests, Android APK, iOS build (no codesign), pgTAP |

## Status

Full app in active development, running on the Supabase cloud project: Supabase Auth sign-in, reads under RLS, writes only through the two RPCs, live updates over Realtime. Migrations `0001`–`0005` are applied in the cloud and covered by pgTAP in CI. Admins change roles for real (`set_staff_role`, the person is signed out). Seed data (#19): 12 departments on 3 floors and 30 fictional patients with their history, in the cloud and in every local `supabase start`. Still to come: offline cache (#48), device test run (#52). Details: [docs/TESTING.md](docs/TESTING.md).

Without `app/.env.json` the app starts on bundled sample data (`app/assets/demo/sample-data.json`) with demo controls, useful for UI work and golden tests. With it, it runs against Supabase.

Core rules: a scan only **opens** a patient, it never changes the location. A transfer is an atomic RPC (`transfer_patient`) with idempotency (`client_request_id`) and conflict control (`expected_version`). Permissions are enforced by the database (RLS + RPC), the UI only mirrors them.

## Testing on phones

The cloud project has five test accounts. Sign in with different ones on several phones at once and check who sees what: a nurse's transfer shows up live on the doctor's phone, an admin's role change signs that person out.

| Account | Role | Name in the app |
|---|---|---|
| `admin@wardline.test` | Admin | Katarzyna Wilk |
| `nurse1@wardline.test` | Nurse | Anna Nowak |
| `nurse2@wardline.test` | Nurse | Marek Kowal |
| `doctor1@wardline.test` | Doctor | Dr Piotr Zając |
| `doctor2@wardline.test` | Doctor | Dr Julia Wróbel |

Password for all five: `Wardline-Test-2026`

> These are throwaway test accounts on fictional data, and this repository is public: anyone who reads this can sign in. If someone messes with the data, reset the passwords (SQL in [docs/BACKEND.md](docs/BACKEND.md#konta-testowe-18)) and stop listing them here.

What each role can do: Nurse moves patients, Doctor changes status, Admin manages staff roles (not patients). Nobody can change their own role.

**Android:** download the APK from the latest [release](https://github.com/NikodemJachec99/Wardline/releases) on the phone and allow installing from unknown sources. Release APKs are built against the cloud project. Or plug the phone in and use `flutter run` as below.

**iPhone:** no installable file without a paid Apple developer account, so you build it on a Mac. Checked on an iPhone 15 (iOS 27.3) with a free Apple ID (Personal Team):

1. Plug the iPhone into the Mac with a cable and unlock it. `xcrun devicectl list devices` should show it as `available (paired)`.
2. Open `app/ios/Runner.xcworkspace` once in Xcode, target **Runner** → **Signing & Capabilities** → pick your team. Don't commit `DEVELOPMENT_TEAM`.
3. Free Apple ID only: remove "Near Field Communication Tag Reading" locally (Xcode, or the `nfc.readersession.formats` key in `app/ios/Runner/Runner.entitlements`). Don't commit that. Without it the app has no NFC, QR works.
4. Create `app/.env.json` (below), then from `app/` build and install a release build, which keeps working after you unplug the phone:

   ```bash
   flutter build ios --release --dart-define-from-file=.env.json
   xcrun devicectl device install app --device <device-id> build/ios/iphoneos/Runner.app
   ```

   Or `flutter run -d <device-id> --dart-define-from-file=.env.json` for a debug run attached to the Mac.
5. First launch fails with "invalid code signature … not been explicitly trusted". On the iPhone: **Settings → General → VPN & Device Management → Apple Development: (your Apple ID) → Trust**, then open Wardline.

A free Apple ID signs for 7 days: after that, build and install again. NFC on iPhone needs the paid Apple Developer Program, see [docs/BACKEND.md](docs/BACKEND.md#ios-nfc-entitlement-issue-11). NFC on Android works with the APK.

`app/.env.json` for the cloud project (the publishable key is public by design; the `service_role` key never goes here):

```json
{
  "SUPABASE_URL": "https://fqbyyrsmmhyvlakacioj.supabase.co",
  "SUPABASE_ANON_KEY": "sb_publishable_DJ6NOCTkKYLk5BBLeA9jyA_mWIdHneA"
}
```

## Test QR codes

Scan these from the screen with the app's QR scanner (Scan → QR). They hold only the patient ID, same as the NFC tags. The patients are in `supabase/seed.sql`, so they open on the cloud project and in demo mode. Location and status are as seeded; they change when someone transfers a patient or changes a status.

<table>
<tr><td align="center"><img src="docs/qr/HPT-7K3M9QX2.svg" width="140" alt="QR HPT-7K3M9QX2"><br><code>HPT-7K3M9QX2</code><br>Jan Kowalczyk, 54<br>Pneumonia<br>LAB · In treatment</td><td align="center"><img src="docs/qr/HPT-4QW8N2KD.svg" width="140" alt="QR HPT-4QW8N2KD"><br><code>HPT-4QW8N2KD</code><br>Maria Zielińska, 67<br>COPD exacerbation<br>ER · Admitted</td><td align="center"><img src="docs/qr/HPT-3HV6PQ8N.svg" width="140" alt="QR HPT-3HV6PQ8N"><br><code>HPT-3HV6PQ8N</code><br>Krystyna Mazur, 72<br>Heart failure<br>INT · Ready for discharge</td></tr>
<tr><td align="center"><img src="docs/qr/HPT-8NC3ZT6R.svg" width="140" alt="QR HPT-8NC3ZT6R"><br><code>HPT-8NC3ZT6R</code><br>Piotr Lewandowski, 35<br>Radius fracture<br>ORT · In treatment</td><td align="center"><img src="docs/qr/HPT-9VG3HJ7N.svg" width="140" alt="QR HPT-9VG3HJ7N"><br><code>HPT-9VG3HJ7N</code><br>Barbara Kwiatkowska, 69<br>Stroke observation<br>NEU · Admitted</td><td align="center"><img src="docs/qr/HPT-5JW9KD4P.svg" width="140" alt="QR HPT-5JW9KD4P"><br><code>HPT-5JW9KD4P</code><br>Helena Dąbrowska, 81<br>Dehydration<br>INT · Admitted</td></tr>
</table>

Free codes: a nurse or doctor who scans one gets "Register patient" and can admit a new patient with that ID. Once someone does, the code opens that patient. `HPT-ZZZZZZZZ` stays unregistered on purpose: it is the "unknown ID" case from acceptance test 6.

<table>
<tr><td align="center"><img src="docs/qr/HPT-NEW00001.svg" width="140" alt="QR HPT-NEW00001"><br><code>HPT-NEW00001</code><br>Not in the database<br>Register a new patient</td><td align="center"><img src="docs/qr/HPT-NEW00002.svg" width="140" alt="QR HPT-NEW00002"><br><code>HPT-NEW00002</code><br>Not in the database<br>Register a new patient</td><td align="center"><img src="docs/qr/HPT-ZZZZZZZZ.svg" width="140" alt="QR HPT-ZZZZZZZZ"><br><code>HPT-ZZZZZZZZ</code><br>Never register it<br>Test: unknown ID</td></tr>
</table>

Printable cards with a spot for an NFC sticker: [tools/generate_tags](tools/generate_tags/README.md).

## Repository layout

```
app/        Flutter app (lib/app, lib/core, lib/data, lib/features/<feature>)
supabase/   config.toml, migrations/, seed.sql, tests/ (pgTAP), functions/
tools/      generate_tags/ (CSV + QR PDF), concurrency_test/
docs/       PLAN.md (source of truth) + architecture, backend, permissions, testing, demo
.github/    CI, templates, Dependabot, CODEOWNERS
```

## Requirements

| Tool | Version |
|---|---|
| Flutter | **3.47.9** stable (pinned in CI, use the same locally) |
| Dart | 3.13.7 (bundled with Flutter) |
| JDK | 17 (Android Gradle Plugin 9.x) |
| Xcode | latest stable, macOS only, for iOS builds |
| Supabase CLI | 3.0.0, installed as the `supabase` command (+ Docker running, for the local stack). How to install: [docs/BACKEND.md](docs/BACKEND.md#od-zera-do-działającego-projektu) |

## Quick start

```bash
git clone https://github.com/NikodemJachec99/Wardline.git
cd Wardline/app
cp .env.example.json .env.json   # fill SUPABASE_URL and SUPABASE_ANON_KEY (anon key only!)
flutter pub get
flutter run --dart-define-from-file=.env.json
```

Run on a physical device: plug it in, `flutter devices`, then `flutter run -d <id> --dart-define-from-file=.env.json`. NFC needs a real phone. iOS also needs the NFC entitlement, see [docs/BACKEND.md](docs/BACKEND.md#ios-nfc-entitlement-issue-11).

Local backend (full steps, incl. Windows: [docs/BACKEND.md](docs/BACKEND.md#od-zera-do-działającego-projektu)):

```bash
supabase start                              # from the repo root, needs Docker: migrations + seed.sql
bash tools/seed_accounts/seed_accounts.sh   # passwords for the 5 test accounts (Git Bash on Windows)
supabase test db                            # pgTAP
supabase db reset                           # only to start over from a clean database
```

The app on the local backend: `app/.env.json` with `"SUPABASE_URL": "http://127.0.0.1:54321"` and `ANON_KEY` from `supabase status`. On an Android phone or emulator run `adb reverse tcp:54321 tcp:54321` first (again after every replug), otherwise the app shows offline.

`.env.json` is git-ignored. The `service_role` key never goes into the app or the repo.

## Team workflow (short)

1. Pick an issue from the **Ready** column on the [project board](https://github.com/users/NikodemJachec99/projects/4).
2. Branch `feat/<issue>-short-name` (or `fix/`, `chore/`, `docs/`, `test/`, `ci/`).
3. Small PR with `Closes #<issue>`, title as a Conventional Commit.
4. Green `ci-ok` + review, then squash merge.

Details: [CONTRIBUTING.md](CONTRIBUTING.md). Plan, priorities and acceptance tests: [docs/PLAN.md](docs/PLAN.md).

## License

[MIT](LICENSE)
