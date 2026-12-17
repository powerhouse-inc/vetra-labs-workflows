#!/usr/bin/env bash
# Tests check-tag-version.sh. Run: bash scripts/check-tag-version.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/check-tag-version.sh"
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

check() { # check <package.json version> <dispatched version>: exit code, output in $work/out
  work=$(mktemp -d)
  printf '{\n  "name": "app",\n  "version": "%s"\n}\n' "$1" > "$work/package.json"
  (cd "$work" && bash "$script" "$2" > "$work/out" 2>&1)
}

check 1.0.2 1.0.2; [ "$?" -eq 0 ] || fail "the same version is refused: $(cat "$work/out")"; rm -rf "$work"
check 1.4.0-beta.2 1.4.0-beta.2; [ "$?" -eq 0 ] || fail "the same pre-release is refused: $(cat "$work/out")"; rm -rf "$work"

check 1.0.1 1.0.2
[ "$?" -eq 1 ] || fail "another version passes"
grep -q "v1.0.2" "$work/out" && grep -q "1.0.1" "$work/out" || fail "the refusal names neither the tag nor package.json's version: $(cat "$work/out")"
rm -rf "$work"

if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "check-tag-version: all tests pass"
