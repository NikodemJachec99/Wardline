# tools/concurrency_test

Acceptance test 8 (PLAN §12.1, #51): N `transfer_patient` calls fired at the same moment with the same `expected_version`, each with its own `client_request_id`. Expected: **exactly 1 success, N−1 × `PT409`, +1 row in `location_history`, `version` +1**.

It signs in as a nurse with the public anon key, so it goes through RLS and the role checks like the app. It never uses `service_role`. SIMULATION ONLY: it really moves a fictional patient (one transfer per round).

## Running

From the repo root, Python 3.10+, no packages needed. Configuration in env or `tools/concurrency_test/.env.local` (git-ignored, never commit it):

```bash
SUPABASE_URL=https://fqbyyrsmmhyvlakacioj.supabase.co
SUPABASE_ANON_KEY=<publishable / anon key from Project Settings › API>
NURSE_EMAIL=nurse1@wardline.test      # default
NURSE_PASSWORD=<from the team password manager>
```

```bash
python3 tools/concurrency_test/concurrency_test.py --calls 50 --rounds 3 --log concurrency.json
```

| Flag | Default | What it does |
|---|---|---|
| `--calls N` | 50 | parallel calls per round |
| `--rounds R` | 1 | rounds, each from the patient's current version |
| `--patient HPT-…` | first patient not discharged | which patient to move |
| `--log FILE` | — | JSON report for [TESTING.md](../../docs/TESTING.md) (test 8, Proof) |

Exit code 0 = every round passed, 1 = a round failed, 2 = configuration or data missing (e.g. no seeded patients, #19).

Example output:

```
round 1: 1 success, 49 × PT409, 0 other · history 4 → 5 · version 3 → 4 · ER → CAR · 812 ms · PASS
RESULT: 1/1 rounds passed · PASS
```

## Tests

```bash
python3 -m unittest discover -s tools/concurrency_test
```

The unit tests run the script against an in-memory fake of the RPC, including a "missing row lock" variant that loses updates, which the script must report as FAIL. The database side (row lock, `PT409`, idempotency) is covered by pgTAP in `supabase/tests/`.
