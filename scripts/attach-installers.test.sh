#!/usr/bin/env bash
# Tests attach-installers.sh against a fake curl that plays GitHub's identity
# token endpoint, Labs' CI routes and object storage.
# Run: bash scripts/attach-installers.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/attach-installers.sh"
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

# A work folder as describe-installers.sh leaves it, and a fake curl first on
# the PATH. MOCK_MODE=refuse makes Labs refuse POST installers.
setup() {
  work=$(mktemp -d)
  mkdir -p "$work/out" "$work/bin" "$work/mock"
  printf 'deb bytes' > "$work/out/app_1.0.1_amd64.deb"
  printf 'appimage bytes' > "$work/out/App_1.0.1.AppImage"
  cat > "$work/installers.json" <<'JSON'
{"version":"1.0.1","files":[
 {"name":"app_1.0.1_amd64.deb","size":9,"sha256":"aa","os":"linux","arch":"x64","kind":"deb"},
 {"name":"App_1.0.1.AppImage","size":14,"sha256":"bb","os":"linux","arch":"x64","kind":"appimage","signature":"c2ln"}]}
JSON
  # Labs holds the .deb already (no upload) and asks for the AppImage.
  cat > "$work/mock/uploads.json" <<'JSON'
{"package":"launchframe-env-test","version":"1.0.1","expiresAt":"2026-12-17T10:00:00Z","files":[
 {"name":"app_1.0.1_amd64.deb","recorded":true,"upload":null},
 {"name":"App_1.0.1.AppImage","recorded":false,"upload":{"method":"PUT","url":"https://objects.example/put/App_1.0.1.AppImage?sig=1","headers":{"x-amz-checksum-sha256":"u7s="}}}]}
JSON
  cat > "$work/bin/curl" <<'MOCK'
#!/usr/bin/env bash
# Fake curl: records what it was asked, answers as GitHub, Labs or storage would.
method=GET url="" auth="" upload="" headers=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    -X) method=$2; shift ;;
    -H) headers+=("$2"); case "$2" in Authorization:*) auth=$2 ;; esac; shift ;;
    --data|--upload-file) [ "$1" = --upload-file ] && upload=$2; shift ;;
    http*) url=$1 ;;
  esac
  shift
done
case "$url" in
  *token-endpoint*)
    n=$(( $(cat "$MOCK_DIR/tokens" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$MOCK_DIR/tokens"
    printf '{"value":"id-token-%s"}' "$n" ;;
  */api/vetra-labs/ci/installers)
    echo "$auth" > "$MOCK_DIR/auth-installers"
    if [ "${MOCK_MODE:-}" = refuse ]; then
      printf '{"error":"launchframe-env-test has no version 1.0.1 in the package registry. Publish it first."}'
      echo "curl: (22) The requested URL returned error: 409" >&2
      exit 22
    fi
    cat "$MOCK_DIR/uploads.json" ;;
  */api/vetra-labs/ci/installers/commit)
    echo "$auth" > "$MOCK_DIR/auth-commit"
    printf '{"package":"launchframe-env-test","version":"1.0.1","recorded":["app_1.0.1_amd64.deb","App_1.0.1.AppImage"]}' ;;
  https://objects.example/*)
    n=$(( $(cat "$MOCK_DIR/put-attempts" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$MOCK_DIR/put-attempts"
    if [ "$n" -le "${MOCK_PUT_FAILS:-0}" ]; then echo "curl: (56) Recv failure: Connection reset by peer" >&2; exit 56; fi
    printf '%s %s %s\n' "$method" "${headers[*]}" "$upload" >> "$MOCK_DIR/puts" ;;
  *) echo "fake curl: unexpected $url" >&2; exit 7 ;;
esac
MOCK
  chmod +x "$work/bin/curl"
}

run() { # run [refuse] [put failures]: the script in the work folder, output in $work/log
  (cd "$work" && PATH="$work/bin:$PATH" MOCK_DIR="$work/mock" MOCK_MODE="${1:-}" \
    MOCK_PUT_FAILS="${2:-0}" ATTACH_RETRY_DELAY=0 \
    VETRA_LABS_URL=https://launchframe.com VERSION=1.0.1 RUNNER_OS=Linux \
    GITHUB_STEP_SUMMARY="$work/summary" \
    ACTIONS_ID_TOKEN_REQUEST_URL="https://pipelines.example/token-endpoint?api-version=2.0" \
    ACTIONS_ID_TOKEN_REQUEST_TOKEN=request-token \
    bash "$script" > "$work/log" 2>&1)
}

# 1. Labs refuses: its words reach the log, not a JSON file.
setup
run refuse
code=$?
[ "$code" -ne 0 ] || fail "a refusal exits 0"
grep -q "Labs refused installers: launchframe-env-test has no version 1.0.1 in the package registry" "$work/log" \
  || fail "Labs' words are not in the log: $(cat "$work/log")"
if grep -qs '::error::' "$work/uploads.json"; then fail "the refusal went into uploads.json"; fi
rm -rf "$work"

# 2. A fresh identity token for each Labs call: the commit comes after every
#    upload, and a token lives about five minutes.
setup
run
code=$?
[ "$code" -eq 0 ] || fail "the attach exits $code: $(cat "$work/log")"
[ "$(cat "$work/mock/tokens" 2>/dev/null)" = 2 ] || fail "tokens fetched: $(cat "$work/mock/tokens" 2>/dev/null), want 2"
[ "$(cat "$work/mock/auth-installers")" != "$(cat "$work/mock/auth-commit" 2>/dev/null)" ] \
  || fail "the commit reused the first call's token"

# 3. The file Labs holds gets no PUT; the other gets one, with Labs' headers.
[ "$(wc -l < "$work/mock/puts" | tr -d ' ')" = 1 ] || fail "PUTs: $(cat "$work/mock/puts")"
grep -q '^PUT x-amz-checksum-sha256: u7s= out/App_1.0.1.AppImage$' "$work/mock/puts" \
  || fail "the AppImage's PUT: $(cat "$work/mock/puts")"
grep -q 'App_1.0.1.AppImage' "$work/summary" || fail "no summary line"
grep -qx 'held already: app_1.0.1_amd64.deb' "$work/log" || fail "the held file is not named plainly: $(grep held "$work/log")"
rm -rf "$work"

# 4. Object storage drops one upload: it is tried again, and the run goes on.
setup
run "" 1
code=$?
[ "$code" -eq 0 ] || fail "one dropped upload fails the run: $(cat "$work/log")"
[ "$(cat "$work/mock/put-attempts" 2>/dev/null)" = 2 ] || fail "upload attempts: $(cat "$work/mock/put-attempts" 2>/dev/null), want 2"
[ -f "$work/mock/auth-commit" ] || fail "no commit after the retried upload"
rm -rf "$work"

# 5. Every attempt fails: the run stops after three, and nothing is committed.
setup
run "" 9
code=$?
[ "$code" -ne 0 ] || fail "three failed uploads exit 0"
[ "$(cat "$work/mock/put-attempts" 2>/dev/null)" = 3 ] || fail "upload attempts: $(cat "$work/mock/put-attempts" 2>/dev/null), want 3"
[ ! -f "$work/mock/auth-commit" ] || fail "committed after a failed upload"
rm -rf "$work"

if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "attach-installers: all tests pass"
