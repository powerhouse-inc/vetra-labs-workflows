#!/usr/bin/env bash
# Builds cli.Dockerfile against the fixture projects in image/test/ (one pnpm,
# one npm, each with the runner's prebuilt dist/ and .ph/connect-build, a
# secret in .ph and a node_modules from the context) and checks what the image
# holds. Needs Docker with BuildKit. Run: bash image/image.test.sh
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

for pm in pnpm npm; do
  image="vetra-labs-workflows-test-$pm"
  args=(--build-arg PACKAGE_MANAGER="$pm")
  [ "$pm" = pnpm ] && args+=(--build-arg PNPM_VERSION=11.5.0)
  if ! docker build -q -f "$here/cli.Dockerfile" --build-context shared="$here" "${args[@]}" -t "$image" "$here/test/$pm" > /dev/null; then
    fail "$pm: the image does not build"
    continue
  fi
  inside() { docker run --rm --entrypoint sh "$image" -c "$1"; }
  inside 'test -f /app/dist/node/index.mjs' || fail "$pm: no dist/ from the context"
  inside 'test -f /app/.ph/connect-build/index.html' || fail "$pm: no .ph/connect-build from the context"
  inside 'test ! -e /app/.ph/secret' || fail "$pm: the rest of .ph came in"
  inside 'test ! -e /app/node_modules/marker' || fail "$pm: the context's node_modules came in"
  inside 'test -x /usr/local/bin/env-host' || fail "$pm: no entrypoint"
  # The entrypoint refuses to start without its database.
  out=$(docker run --rm "$image" 2>&1); code=$?
  [ "$code" -eq 64 ] || fail "$pm: without PH_SWITCHBOARD_DATABASE_URL the image exits $code, want 64"
  grep -q PH_SWITCHBOARD_DATABASE_URL <<<"$out" || fail "$pm: the refusal doesn't name PH_SWITCHBOARD_DATABASE_URL: $out"
  docker rmi -f "$image" > /dev/null 2>&1
done

if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "image: all tests pass"
