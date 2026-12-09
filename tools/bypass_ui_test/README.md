# tools/bypass_ui_test

Acceptance test 5, "bypass UI" (PLAN §12, #32): five `curl` requests that skip the app and try what the UI hides. The database must refuse each one. Details and the same commands by hand: [docs/PERMISSIONS.md](../../docs/PERMISSIONS.md#bypass-ui-test-acceptance-test-5).

```bash
bash tools/bypass_ui_test/bypass_ui.sh
```

Needs `bash` and `curl` (Git Bash on Windows). Configuration in env or `tools/bypass_ui_test/.env.local` (git-ignored; `tools/concurrency_test/.env.local` is read too):

```bash
SUPABASE_URL=https://fqbyyrsmmhyvlakacioj.supabase.co
SUPABASE_ANON_KEY=<publishable / anon key>   # never service_role
NURSE_EMAIL=nurse1@wardline.test             # default
NURSE_PASSWORD=<from the team password manager>
```

The `.env.local` file is parsed as `KEY=VALUE` lines, never executed. Secrets are never printed. Nothing in the database changes: every request is refused.

Example output:

```
== 1. A nurse changes a status through the RPC -> PT403
$ curl -X POST $URL/rest/v1/rpc/set_patient_status -H "apikey: $ANON" -H "Authorization: Bearer $NURSE_JWT" -d '{..."p_status":"discharged"...}'
HTTP 403  {"code":"PT403","details":null,"hint":"Only doctors can change a patient's status.","message":"FORBIDDEN"}
PASS: HTTP 403, PT403 FORBIDDEN
...
RESULT: all 5 checks passed. The database refused every change the UI hides.
```

Exit code: `0` all passed, `1` a check failed, `2` configuration missing or sign-in failed.
