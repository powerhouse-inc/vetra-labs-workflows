#!/usr/bin/env bash
# Attaches a build's installers to their version in Vetra Labs' installer
# registry, for the Release workflow's installers job. Run after
# describe-installers.sh, in the folder holding its installers.json and out/.
#
# Needs VETRA_LABS_URL, VERSION, RUNNER_OS, GITHUB_STEP_SUMMARY, and GitHub's
# ACTIONS_ID_TOKEN_REQUEST_URL and ACTIONS_ID_TOKEN_REQUEST_TOKEN (the job's
# permission id-token: write). ATTACH_RETRY_DELAY sets the seconds before
# the first retry of an upload (default 5; the second waits twice as long).
#
# Labs checks that the version is in the package registry and answers a PUT
# per file, which object storage checks against the file's SHA-256; a file it
# holds already with the same bytes gets no upload. On commit Labs checks each
# object and records it: members can then download it, and installed apps are
# offered the update.
#
# Not -u: bash 3.2, macOS' own, calls an empty array unbound.
set -eo pipefail

audience=$(jq -rn --arg a "$VETRA_LABS_URL" '$a|@uri' | tr -d '\r')
# GitHub's identity token for Labs. It lives about five minutes, so each Labs
# call gets a fresh one: the commit comes after every upload.
fresh_token() {
  token=$(curl -sSf -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
    "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=$audience" | jq -r .value | tr -d '\r')
  echo "::add-mask::$token"
}
# labs <route>: POST installers.json to the route; the answer on stdout. A
# refusal's body is Labs' { error }: its words go to the log, on stderr.
labs() {
  local answer
  if ! answer=$(curl -sS --fail-with-body -X POST -H "Authorization: Bearer $token" \
    -H "content-type: application/json" --data @installers.json "$VETRA_LABS_URL/api/vetra-labs/ci/$1"); then
    echo "::error::Labs refused $1: $(jq -r '.error // empty' <<<"$answer" 2>/dev/null || true)" >&2
    return 1
  fi
  printf '%s' "$answer" | tr -d '\r'
}
# put <name> <url> [curl header arguments]: one upload, tried up to three
# times (object storage checks the bytes against the SHA-256 each time).
put() {
  local name=$1 url=$2 attempt
  shift 2
  for attempt in 1 2 3; do
    if curl -sS --fail-with-body -X PUT "$@" --upload-file "out/$name" "$url"; then return 0; fi
    if [ "$attempt" -lt 3 ]; then
      echo "upload of $name failed (attempt $attempt of 3), trying again"
      sleep $(( ${ATTACH_RETRY_DELAY:-5} * attempt ))
    fi
  done
  echo "::error::upload of $name failed three times" >&2
  return 1
}
fresh_token
labs installers > uploads.json
jq -r '.files[] | select(.upload == null) | .name' uploads.json | tr -d '\r' | while IFS= read -r name; do
  echo "held already: $name"
done
jq -c '.files[] | select(.upload != null)' uploads.json | tr -d '\r' | while IFS= read -r f; do
  name=$(jq -r .name <<<"$f" | tr -d '\r')
  url=$(jq -r .upload.url <<<"$f" | tr -d '\r')
  headers=()
  while IFS= read -r header; do headers+=(-H "$header"); done \
    < <(jq -r '.upload.headers // {} | to_entries[] | "\(.key): \(.value)"' <<<"$f" | tr -d '\r')
  echo "uploading $name"
  put "$name" "$url" "${headers[@]}"
done
fresh_token
labs installers/commit > recorded.json
echo "Installers of $VERSION on $RUNNER_OS: $(jq -r '[.files[].name] | join(", ")' installers.json | tr -d '\r')" >> "$GITHUB_STEP_SUMMARY"
