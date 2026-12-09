# Permissions

> Source: [PLAN.md §2.2](PLAN.md#22-macierz-uprawnień-egzekwowana-w-bazie). SIMULATION ONLY: every account and patient is fictional.

The app hides actions a role can't take, but that is only UX. **The database decides.** Every rule below holds for a request that skips the app entirely (acceptance test 5, "bypass UI").

## Matrix

| Operation | Nurse | Doctor | Admin | Anon (no sign-in) |
|---|---|---|---|---|
| Read patients and history | ✅ | ✅ | ✅ | ❌ |
| Move a patient (`transfer_patient`) | ✅ | ❌ PT403 | ❌ PT403 | ❌ 42501 |
| Change a status (`set_patient_status`) | ❌ PT403 | ✅ | ❌ PT403 | ❌ 42501 |
| Write any table directly (REST `POST`/`PATCH`/`DELETE`) | ❌ 42501 | ❌ 42501 | ❌ 42501 | ❌ 42501 |
| Edit or delete history | ❌ | ❌ | ❌ | ❌ (not even the owner or `service_role`: PT403) |
| Change a role (`set_staff_role`) | ❌ PT403 | ❌ PT403 | ✅ other staff only, not their own (PT422) | ❌ 42501 |

Scanning (NFC/QR) is a read: it opens a patient and never writes.

## How the database enforces it

| Layer | What it does | Where |
|---|---|---|
| Grants | `anon` has no privileges on the tables. `authenticated` has `SELECT` only, so a direct write fails with `42501 permission denied` instead of silently changing 0 rows. | `supabase/migrations/0002_rls.sql` |
| RLS | On for all 5 tables. Only read policies (`for select to authenticated`); no write policies. | `0002_rls.sql` |
| RPCs | `transfer_patient`, `set_patient_status` and `set_staff_role` are the only write paths. They are `SECURITY DEFINER` (they run as the owner, so they can write despite the grants) and therefore check the caller themselves: no session → `PT401`, wrong role → `PT403`. Time and author come from the server (`now()`, `auth.uid()`). `EXECUTE` is granted to `authenticated` only. | `0003_rpc.sql`, `0005_admin_roles.sql` |
| Append-only history | `UPDATE`, `DELETE` and `TRUNCATE` on `location_history` and `status_history` raise `PT403` for everyone. | `0002_rls.sql` |

PostgREST turns an error code `PTxxx` into HTTP status `xxx`. A `42501` becomes HTTP `403` for a signed-in user and `401` without one.

## Bypass UI test (acceptance test 5)

### One command

```bash
bash tools/bypass_ui_test/bypass_ui.sh
```

It runs the five requests below and prints `PASS`/`FAIL` for each. Configure it once in `tools/bypass_ui_test/.env.local` (git-ignored; the `tools/concurrency_test/.env.local` file works too):

```bash
SUPABASE_URL=https://fqbyyrsmmhyvlakacioj.supabase.co
SUPABASE_ANON_KEY=<publishable / anon key from Project Settings › API>
NURSE_PASSWORD=<nurse1's password from the team password manager>
```

Keys, passwords and tokens are never printed, so it is safe on a projector. Every request is refused by design, so nothing in the database changes. Exit code: `0` all passed, `1` a check failed, `2` configuration missing.

### The same requests by hand

Set the variables first, off-screen:

```bash
URL=https://fqbyyrsmmhyvlakacioj.supabase.co
ANON=<publishable / anon key>
NURSE_JWT=$(curl -s "$URL/auth/v1/token?grant_type=password" \
  -H "apikey: $ANON" -H "Content-Type: application/json" \
  -d '{"email":"nurse1@wardline.test","password":"<from the password manager>"}' \
  | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p')
PATIENT=00000000-0000-4000-8000-000000000000   # any UUID works, see below
```

**1. A nurse changes a status through the RPC → `PT403`**

```bash
curl -s -X POST "$URL/rest/v1/rpc/set_patient_status" \
  -H "apikey: $ANON" -H "Authorization: Bearer $NURSE_JWT" -H "Content-Type: application/json" \
  -d "{\"p_patient_id\":\"$PATIENT\",\"p_status\":\"discharged\",\"p_expected_version\":1,
       \"p_request_id\":\"00000000-0000-4000-8000-0000000000a5\",\"p_reason\":\"bypass test\"}"
```

**2. A nurse writes the table directly, skipping the RPC → permission denied**

```bash
curl -s -X PATCH "$URL/rest/v1/patients?id=eq.$PATIENT" \
  -H "apikey: $ANON" -H "Authorization: Bearer $NURSE_JWT" -H "Content-Type: application/json" \
  -H "Prefer: return=representation" -d '{"status":"discharged"}'
```

**3. No user token (anon key only) calls the RPC → 401**

```bash
curl -s -X POST "$URL/rest/v1/rpc/set_patient_status" \
  -H "apikey: $ANON" -H "Content-Type: application/json" -d '{}'
```

**4. No user token reads patients → 401**

```bash
curl -s "$URL/rest/v1/patients?select=patient_code" -H "apikey: $ANON"
```

**5. No API key at all → 401**

```bash
curl -s "$URL/rest/v1/patients?select=patient_code"
```

### Expected results

| # | HTTP | Body |
|---|---|---|
| 1 | 403 | `"code":"PT403"`, `"message":"FORBIDDEN"`, hint "Only doctors can change a patient's status." |
| 2 | 403 | `"code":"42501"`, "permission denied for table patients" |
| 3 | 401 | `"code":"42501"`, "permission denied for function set_patient_status" |
| 4 | 401 | `"code":"42501"`, "permission denied for table patients" |
| 5 | 401 | "No API key found in request" (Supabase API gateway, before the database) |

**Any UUID works as the patient.** The RPC checks the role before it looks the patient up, and a missing grant is refused before any row is read, so the test needs no seeded patient and can't change one.

### Automated

The same rules run in CI on every PR (`supabase-db-test`, pgTAP):

- `supabase/tests/0002_rls_test.sql`: RLS, policies, exact grants, direct writes → `42501`, anon reads nothing
- `supabase/tests/0002_history_append_only_test.sql`: history edits → `PT403`, also for the owner and `service_role`
- `supabase/tests/0003_set_patient_status_roles_test.sql`: only a doctor changes a status
- `supabase/tests/0004_rls_and_rpc_test.sql`: role checks, PT404/409/422, idempotency, transfer effects
- `supabase/tests/0005_admin_roles_test.sql`: only an admin changes roles, never their own, the change ends the person's sessions
