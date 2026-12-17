#!/usr/bin/env bash
# Says whether the desktop shell's Cargo.lock after a build differs from the
# one the repository holds, for the Release workflow's installers job. Prints
# changed=true or changed=false (for $GITHUB_OUTPUT) and, when it changed, a
# warning that says to commit it: the runner keeps a committed Cargo.lock, so
# every later build compiles the same crates.
set -euo pipefail

lock=hosts/desktop/tauri-shell/Cargo.lock
if [ ! -f "$lock" ]; then
  echo "changed=false"
elif git ls-files --error-unmatch "$lock" >/dev/null 2>&1 && git diff --quiet -- "$lock"; then
  echo "changed=false"
else
  echo "::warning::$lock is new or changed: commit the one attached to this run (artifact cargo-lock-${RUNNER_OS:-this-system}), so later builds compile the same crates."
  echo "changed=true"
fi
