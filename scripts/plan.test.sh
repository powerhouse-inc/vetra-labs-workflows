#!/usr/bin/env bash
# Tests plan.sh against fixture projects. Run: bash scripts/plan.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/plan.sh"
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

# project <package.json> [lockfile]: a fixture project in $work/p.
project() {
  work=$(mktemp -d)
  mkdir -p "$work/p"
  printf '%s\n' "$1" > "$work/p/package.json"
  [ -n "${2:-}" ] && printf 'lock\n' > "$work/p/$2"
  return 0
}
desktop() { # desktop <app.json>
  mkdir -p "$work/p/hosts/desktop"
  printf '%s\n' "$1" > "$work/p/hosts/desktop/app.json"
}
# plan [labs url] [pnpm version]: exit code in $code, outputs in $work/out, summary in $work/summary.
plan() {
  (LABS_URL="${1-https://labs.example}" PNPM_VERSION="${2-}" GITHUB_STEP_SUMMARY="$work/summary" \
    bash "$script" "$work/p" > "$work/out" 2>&1)
  code=$?
}
has() { grep -qx "$1" "$work/out" || fail "$2: want '$1' in: $(tr '\n' ' ' < "$work/out")"; }

PKG='{"name":"app","devDependencies":{"@powerhousedao/ph-cli":"6.4.0-next.16"}}'
UPDATES='{"identifier":"a.b","productName":"app","icon":"./icon.png","updates":{"endpoints":["https://get.labs.example/x"],"pubkey":"k"}}'

# 1. Not connected: green, nothing to do, the summary says what turns it on.
project "$PKG" pnpm-lock.yaml; plan ""
[ "$code" -eq 0 ] || fail "not connected exits $code"
has connected=false "not connected"
grep -q VETRA_LABS_URL "$work/summary" || fail "the summary doesn't name VETRA_LABS_URL"
rm -rf "$work"

# 2. pnpm with the caller's version; with packageManager, which wins; with neither.
project "$PKG" pnpm-lock.yaml; plan https://labs.example 11.5.0
has connected=true "pnpm"; has package_manager=pnpm "pnpm"; has pnpm_version=11.5.0 "pnpm version from the caller"
rm -rf "$work"
project '{"name":"app","packageManager":"pnpm@11.5.0","devDependencies":{"@powerhousedao/ph-cli":"6.4.0-next.16"}}' pnpm-lock.yaml; plan https://labs.example 10.0.0
has package_manager=pnpm "packageManager"; has pnpm_version= "packageManager wins over the caller"
rm -rf "$work"
project "$PKG" pnpm-lock.yaml; plan https://labs.example ""
[ "$code" -eq 1 ] || fail "pnpm without a version exits $code"
grep -q packageManager "$work/out" || fail "the refusal doesn't say how: $(cat "$work/out")"
rm -rf "$work"

# 3. npm; yarn, bun and no lockfile are refused by name.
project "$PKG" package-lock.json; plan
has package_manager=npm "npm"; [ "$code" -eq 0 ] || fail "npm exits $code"
rm -rf "$work"
for lock in yarn.lock bun.lockb bun.lock; do
  project "$PKG" "$lock"; plan
  [ "$code" -eq 1 ] || fail "$lock exits $code"
  grep -q "$lock" "$work/out" || fail "the $lock refusal doesn't name it: $(cat "$work/out")"
  rm -rf "$work"
done
project "$PKG"; plan
[ "$code" -eq 1 ] || fail "no lockfile exits $code"; grep -qi lockfile "$work/out" || fail "no lockfile: $(cat "$work/out")"
rm -rf "$work"

# 4. The desktop host: none, no updates, updates with a ph-cli new enough or not.
project "$PKG" package-lock.json; plan
has desktop=false "no app.json"; grep -q 'app.json' "$work/summary" || fail "the summary doesn't say why there are no installers"
rm -rf "$work"
project "$PKG" package-lock.json; desktop '{"identifier":"a.b","productName":"app","icon":"./icon.png","updates":null}'; plan
has desktop=false "updates null"; grep -q updates "$work/summary" || fail "the summary doesn't name updates"
rm -rf "$work"
for v in 6.4.0-next.16 '^6.4.0-next.16' '~6.4.0-next.20' 6.4.0 6.5.0-dev.1 7.0.0; do
  project "{\"name\":\"app\",\"devDependencies\":{\"@powerhousedao/ph-cli\":\"$v\"}}" package-lock.json; desktop "$UPDATES"; plan
  [ "$code" -eq 0 ] || fail "ph-cli $v exits $code: $(cat "$work/out")"; has desktop=true "ph-cli $v"
  rm -rf "$work"
done
for v in 6.4.0-next.15 6.4.0-next.9 6.3.9 'workspace:*' latest; do
  project "{\"name\":\"app\",\"dependencies\":{\"@powerhousedao/ph-cli\":\"$v\"}}" package-lock.json; desktop "$UPDATES"; plan
  [ "$code" -eq 1 ] || fail "ph-cli $v exits $code"
  grep -qF -- "$v" "$work/out" || fail "the refusal doesn't name $v: $(cat "$work/out")"
  rm -rf "$work"
done
project '{"name":"app"}' package-lock.json; desktop "$UPDATES"; plan
[ "$code" -eq 1 ] || fail "no ph-cli exits $code"; grep -q 'ph-cli' "$work/out" || fail "no ph-cli: $(cat "$work/out")"
rm -rf "$work"

# 5. A refusal reaches the job log: the workflow captures stdout for
#    $GITHUB_OUTPUT, so the ::error:: line must be on stderr.
project "$PKG" yarn.lock
(LABS_URL=https://labs.example GITHUB_STEP_SUMMARY="$work/summary" bash "$script" "$work/p" > "$work/stdout" 2> "$work/stderr")
grep -q '::error::.*yarn.lock' "$work/stderr" || fail "the refusal is not on stderr: $(cat "$work/stderr")"
if grep -q '::error::' "$work/stdout"; then fail "the refusal went to stdout, which the workflow captures"; fi
rm -rf "$work"

if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "plan: all tests pass"
