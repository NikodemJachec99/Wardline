#!/usr/bin/env bash
# Acceptance test 5, "bypass UI" (PLAN §12, #32): the backend refuses changes
# that the app would never offer, even when someone calls the API directly.
# Runs the curl commands from docs/PERMISSIONS.md against a Supabase project
# and prints PASS/FAIL for each.
#
#   bash tools/bypass_ui_test/bypass_ui.sh
#
# Configuration (env, or a git-ignored .env.local; the same file as
# tools/concurrency_test works too):
#   SUPABASE_URL       https://<ref>.supabase.co
#   SUPABASE_ANON_KEY  publishable / anon key (never service_role)
#   NURSE_EMAIL        default nurse1@wardline.test
#   NURSE_PASSWORD     from the team password manager
#
# Secrets are never printed: commands are shown with $ANON and $NURSE_JWT.
# Every call here is refused by design, so nothing in the database changes.
# Exit code: 0 all passed, 1 a check failed, 2 configuration missing.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# KEY=VALUE lines only; the file is parsed, never executed. Values already
# set in the environment win.
load_env() {
  [ -f "$1" ] || return 0
  while IFS='=' read -r key value; do
    key="${key//[[:space:]]/}"
    case "$key" in ''|\#*) continue ;; esac
    value="${value%$'\r'}"
    value="${value#\"}"; value="${value%\"}"
    [ -n "${!key:-}" ] || export "$key=$value"
  done < "$1"
}
load_env "$here/.env.local"
load_env "$here/../concurrency_test/.env.local"

NURSE_EMAIL="${NURSE_EMAIL:-nurse1@wardline.test}"
missing=()
for v in SUPABASE_URL SUPABASE_ANON_KEY NURSE_PASSWORD; do
  [ -n "${!v:-}" ] || missing+=("$v")
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "Missing ${missing[*]} (env or tools/bypass_ui_test/.env.local)" >&2
  exit 2
fi
URL="${SUPABASE_URL%/}"
ANON="$SUPABASE_ANON_KEY"

# Any UUID works: the role check runs before the patient lookup, and a
# missing grant is refused before any row is read.
PATIENT="00000000-0000-4000-8000-000000000000"
STATUS_BODY="{\"p_patient_id\":\"$PATIENT\",\"p_status\":\"discharged\",\"p_expected_version\":1,\"p_request_id\":\"00000000-0000-4000-8000-0000000000a5\",\"p_reason\":\"bypass test\"}"

body_file="$(mktemp)"
trap 'rm -f "$body_file"' EXIT
failed=0

# check <title> <shown command> <expected HTTP> <what we expect, for people> <body regex (ERE)> -- curl args...
check() {
  local title="$1" shown="$2" want_status="$3" want_label="$4" want_text="$5"
  shift 6
  local status
  status="$(curl -s -o "$body_file" -w '%{http_code}' "$@")"
  local body
  body="$(head -c 300 "$body_file")"
  echo
  echo "== $title"
  echo "\$ $shown"
  echo "HTTP $status  $body"
  if [ "$status" = "$want_status" ] && grep -Eq -- "$want_text" "$body_file"; then
    echo "PASS: HTTP $want_status, $want_label"
  else
    echo "FAIL: expected HTTP $want_status, $want_label"
    failed=1
  fi
}

echo "Signing in as $NURSE_EMAIL ..."
login="$(curl -s "$URL/auth/v1/token?grant_type=password" \
  -H "apikey: $ANON" -H "Content-Type: application/json" \
  -d "{\"email\":\"$NURSE_EMAIL\",\"password\":\"$NURSE_PASSWORD\"}")"
NURSE_JWT="$(printf '%s' "$login" | sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
if [ -z "$NURSE_JWT" ]; then
  echo "Sign-in failed: $(printf '%s' "$login" | head -c 200)" >&2
  exit 2
fi
echo "Signed in (token not shown)."

check "1. A nurse changes a status through the RPC -> PT403" \
  "curl -X POST \$URL/rest/v1/rpc/set_patient_status -H \"apikey: \$ANON\" -H \"Authorization: Bearer \$NURSE_JWT\" -d '{...\"p_status\":\"discharged\"...}'" \
  403 "PT403 FORBIDDEN" '"code"[[:space:]]*:[[:space:]]*"PT403"' -- \
  -X POST "$URL/rest/v1/rpc/set_patient_status" \
  -H "apikey: $ANON" -H "Authorization: Bearer $NURSE_JWT" -H "Content-Type: application/json" \
  -d "$STATUS_BODY"

check "2. A nurse writes the patients table directly (PATCH, no RPC) -> permission denied" \
  "curl -X PATCH \"\$URL/rest/v1/patients?id=eq.$PATIENT\" -H \"apikey: \$ANON\" -H \"Authorization: Bearer \$NURSE_JWT\" -d '{\"status\":\"discharged\"}'" \
  403 "42501 permission denied for table patients" '"code"[[:space:]]*:[[:space:]]*"42501"' -- \
  -X PATCH "$URL/rest/v1/patients?id=eq.$PATIENT" \
  -H "apikey: $ANON" -H "Authorization: Bearer $NURSE_JWT" -H "Content-Type: application/json" \
  -H "Prefer: return=representation" -d '{"status":"discharged"}'

check "3. No user token (anon key only) calls the RPC -> 401" \
  "curl -X POST \$URL/rest/v1/rpc/set_patient_status -H \"apikey: \$ANON\" -d '{...}'" \
  401 "42501 permission denied for function set_patient_status" '"code"[[:space:]]*:[[:space:]]*"42501"' -- \
  -X POST "$URL/rest/v1/rpc/set_patient_status" \
  -H "apikey: $ANON" -H "Content-Type: application/json" -d "$STATUS_BODY"

check "4. No user token reads patients -> 401" \
  "curl \"\$URL/rest/v1/patients?select=patient_code\" -H \"apikey: \$ANON\"" \
  401 "42501 permission denied for table patients" '"code"[[:space:]]*:[[:space:]]*"42501"' -- \
  "$URL/rest/v1/patients?select=patient_code" -H "apikey: $ANON"

check "5. No API key at all -> 401" \
  "curl \"\$URL/rest/v1/patients?select=patient_code\"" \
  401 "No API key found in request" 'No API key' -- \
  "$URL/rest/v1/patients?select=patient_code"

echo
if [ "$failed" = 0 ]; then
  echo "RESULT: all 5 checks passed. The database refused every change the UI hides."
else
  echo "RESULT: a check failed, see above."
fi
exit "$failed"
