#!/usr/bin/env bash
# Decides what a release run does, for the release workflow's first job, so a
# project that is not ready starts no runner it does not need.
#
#   plan.sh <projectDir>
#
# Reads LABS_URL (the caller's VETRA_LABS_URL) and PNPM_VERSION (the caller's
# pnpm-version) from the environment. Prints, for $GITHUB_OUTPUT:
#   connected        true when LABS_URL names an install
#   desktop          true when hosts/desktop/app.json turns updates on
#   package_manager  pnpm or npm, by the lockfile
#   pnpm_version     the pnpm to set up; empty when package.json names it
#                    (packageManager), which pnpm/action-setup then reads
# and appends why to $GITHUB_STEP_SUMMARY. Refuses (exit 1, ::error::) what the
# release cannot handle: yarn, bun, no lockfile, pnpm with no version, and a
# desktop host with updates on a ph-cli older than 6.4.0-next.16.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: plan.sh <projectDir>" >&2
  exit 2
fi
dir=$1
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
# The first ph-cli whose desktop build folds the stack (PH_DESKTOP_BUNDLE_BACKEND),
# without which the Windows and Linux installers do not build.
PH_CLI_FLOOR=6.4.0-next.16

note() { echo "$1" >> "$summary"; }
refuse() { echo "::error::$1" >&2; note "**Refused:** $1"; exit 1; }
pkg() { jq -r "$1" "$dir/package.json" | tr -d '\r'; }

if [ -z "${LABS_URL:-}" ]; then
  note "Not connected to a Vetra Labs install: set the repository variable \`VETRA_LABS_URL\` to the install's address (https://<domain>), and nothing runs until then."
  printf 'connected=false\ndesktop=false\npackage_manager=\npnpm_version=\n'
  exit 0
fi

if [ -f "$dir/pnpm-lock.yaml" ]; then
  manager=pnpm
elif [ -f "$dir/package-lock.json" ]; then
  manager=npm
else
  for lock in yarn.lock bun.lockb bun.lock; do
    [ -f "$dir/$lock" ] && refuse "$lock: this workflow releases pnpm and npm projects only."
  done
  refuse "No lockfile (pnpm-lock.yaml or package-lock.json): install the dependencies and commit the lockfile."
fi

pnpm_version=""
if [ "$manager" = pnpm ]; then
  if [[ "$(pkg '.packageManager // ""')" == pnpm@* ]]; then
    pnpm_version=""
  elif [ -n "${PNPM_VERSION:-}" ]; then
    pnpm_version=$PNPM_VERSION
  else
    refuse "Which pnpm? Set packageManager in package.json (\"pnpm@<version>\") or pnpm-version in the calling workflow."
  fi
fi

desktop=false
app="$dir/hosts/desktop/app.json"
if [ ! -f "$app" ]; then
  note "No installers: the project has no hosts/desktop/app.json (\`ph generate desktop-shell\` makes one)."
elif [ "$(jq -r '.updates // null | type' "$app" | tr -d '\r')" != object ]; then
  note "No installers: hosts/desktop/app.json has no \`updates\`, and Labs takes only installers an installed app can update from."
else
  spec=$(pkg '.dependencies["@powerhousedao/ph-cli"] // .devDependencies["@powerhousedao/ph-cli"] // ""')
  [ -n "$spec" ] || refuse "The desktop host needs @powerhousedao/ph-cli $PH_CLI_FLOOR or newer in package.json; it names none."
  version=$(printf '%s' "$spec" | sed -E 's/^[[:space:]]*(\^|~|>=|=|v)?[[:space:]]*//; s/[[:space:]].*$//')
  if ! node -e '
    const parse = (v) => { const m = /^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$/.exec(v); return m && { core: m.slice(1, 4).map(Number), pre: m[4] ? m[4].split(".") : [] }; };
    const cmpId = (a, b) => { const na = /^\d+$/.test(a), nb = /^\d+$/.test(b); if (na && nb) return Number(a) - Number(b); if (na) return -1; if (nb) return 1; return a < b ? -1 : a > b ? 1 : 0; };
    const cmp = (a, b) => { for (let i = 0; i < 3; i++) if (a.core[i] !== b.core[i]) return a.core[i] - b.core[i];
      if (!a.pre.length || !b.pre.length) return b.pre.length - a.pre.length;
      for (let i = 0; i < Math.max(a.pre.length, b.pre.length); i++) { if (i >= a.pre.length) return -1; if (i >= b.pre.length) return 1; const c = cmpId(a.pre[i], b.pre[i]); if (c) return c; } return 0; };
    const v = parse(process.argv[1]), floor = parse(process.argv[2]);
    process.exit(v && cmp(v, floor) >= 0 ? 0 : 1);' "$version" "$PH_CLI_FLOOR"; then
    refuse "The desktop host needs @powerhousedao/ph-cli $PH_CLI_FLOOR or newer; package.json names \"$spec\"."
  fi
  desktop=true
  note "Installers: on (hosts/desktop/app.json has updates; @powerhousedao/ph-cli $spec)."
fi

note "Release to $LABS_URL with $manager${pnpm_version:+ $pnpm_version}."
printf 'connected=true\ndesktop=%s\npackage_manager=%s\npnpm_version=%s\n' "$desktop" "$manager" "$pnpm_version"
