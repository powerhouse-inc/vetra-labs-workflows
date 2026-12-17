#!/usr/bin/env bash
# Tests own-commit.sh against a fake curl that plays GitHub's identity token
# endpoint. Run: bash scripts/own-commit.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/own-commit.sh"
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }
b64url() { base64 | tr -d '\n=' | tr '+/' '-_'; }

# run <payload json>: the script with a fake curl answering a token with that payload.
run() {
  work=$(mktemp -d)
  mkdir -p "$work/bin"
  local jwt
  jwt="$(printf '{"alg":"RS256"}' | b64url).$(printf '%s' "$1" | b64url).c2ln"
  printf '#!/usr/bin/env bash\nprintf %%s %q\n' "{\"value\":\"$jwt\"}" > "$work/bin/curl"
  chmod +x "$work/bin/curl"
  (PATH="$work/bin:$PATH" ACTIONS_ID_TOKEN_REQUEST_URL="https://pipelines.example/token?api-version=2.0" \
    ACTIONS_ID_TOKEN_REQUEST_TOKEN=request bash "$script" > "$work/out" 2>&1)
}

sha=0123456789abcdef0123456789abcdef01234567
# 1. A called workflow's token: its repository and commit.
run "{\"repository\":\"acme/app\",\"job_workflow_ref\":\"powerhouse-inc/vetra-labs-workflows/.github/workflows/release.yml@refs/tags/v1\",\"job_workflow_sha\":\"$sha\"}"
[ "$?" -eq 0 ] || fail "exit code: $(cat "$work/out")"
grep -qx 'repository=powerhouse-inc/vetra-labs-workflows' "$work/out" || fail "repository: $(cat "$work/out")"
grep -qx "sha=$sha" "$work/out" || fail "sha: $(cat "$work/out")"
rm -rf "$work"

# 2. A token without the claims (an old runner, or not a called workflow): refused.
run '{"repository":"acme/app"}'
[ "$?" -eq 1 ] || fail "a token without job_workflow_sha passes"
grep -q '::error::' "$work/out" || fail "no error line: $(cat "$work/out")"
rm -rf "$work"

if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "own-commit: all tests pass"
