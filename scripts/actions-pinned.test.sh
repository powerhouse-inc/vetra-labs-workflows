#!/usr/bin/env bash
# Every action this repository's workflows use from another repository is
# pinned to a full commit: these jobs can mint a token Labs accepts and hold
# the update key, so a tag or branch moved on another side must not reach them
# without a reviewed change here (Dependabot proposes the updates).
# Run: bash scripts/actions-pinned.test.sh
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
unpinned=$(grep -nE '^\s*-?\s*uses:\s*[^./][^@[:space:]]*@' "$root"/.github/workflows/*.yml \
  | grep -vE '@[0-9a-f]{40}([[:space:]]|$)' || true)
if [ -n "$unpinned" ]; then
  echo "FAIL: actions not pinned to a commit:"
  printf '%s\n' "$unpinned"
  exit 1
fi
echo "actions-pinned: all tests pass"
