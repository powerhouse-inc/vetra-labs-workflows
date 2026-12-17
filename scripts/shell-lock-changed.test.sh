#!/usr/bin/env bash
# Tests shell-lock-changed.sh. Run: bash scripts/shell-lock-changed.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/shell-lock-changed.sh"
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

repo() { # a repository with the shell folder; $1 = commit a lock (yes/no)
  work=$(mktemp -d)
  git -C "$work" init -q
  git -C "$work" config user.email test@example.invalid
  git -C "$work" config user.name test
  mkdir -p "$work/hosts/desktop/tauri-shell"
  printf 'seed\n' > "$work/README"
  [ "$1" = yes ] && printf 'version = 4\n[[package]]\nname = "a"\n' > "$work/hosts/desktop/tauri-shell/Cargo.lock"
  git -C "$work" add -A && git -C "$work" commit -qm seed
}
status() { (cd "$work" && bash "$script" > "$work/.out" 2>&1); cat "$work/.out"; }

# 1. The build made a lock the repository does not hold yet.
repo no
printf 'version = 4\n' > "$work/hosts/desktop/tauri-shell/Cargo.lock"
out=$(status)
grep -qx 'changed=true' <<<"$out" || fail "a new lock: $out"
grep -q '::warning::' <<<"$out" || fail "a new lock gives no warning: $out"
rm -rf "$work"

# 2. The build left the committed lock as it was.
repo yes
out=$(status)
grep -qx 'changed=false' <<<"$out" || fail "an unchanged lock: $out"
if grep -q '::warning::' <<<"$out"; then fail "an unchanged lock warns: $out"; fi
rm -rf "$work"

# 3. The build changed the committed lock (a newer shell crate, say).
repo yes
printf 'version = 4\n[[package]]\nname = "b"\n' > "$work/hosts/desktop/tauri-shell/Cargo.lock"
out=$(status)
grep -qx 'changed=true' <<<"$out" || fail "a changed lock: $out"
rm -rf "$work"

# 4. No lock at all (the build never reached cargo): nothing to attach.
repo no
out=$(status)
grep -qx 'changed=false' <<<"$out" || fail "no lock: $out"
rm -rf "$work"

if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "shell-lock-changed: all tests pass"
