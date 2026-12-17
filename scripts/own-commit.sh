#!/usr/bin/env bash
# Says which commit of this repository the running release workflow is, for
# its plan job: the caller referenced it by a tag (@v1, @v1.0.3), and every job
# checks out that exact commit, so a caller pinned at an older tag runs that
# tag's scripts. Reads it from GitHub's identity token for the run, whose
# claims job_workflow_ref and job_workflow_sha name the called workflow.
#
# Needs ACTIONS_ID_TOKEN_REQUEST_URL and ACTIONS_ID_TOKEN_REQUEST_TOKEN (the
# caller's permission id-token: write). Prints repository=<owner/name> and
# sha=<commit> for $GITHUB_OUTPUT.
set -euo pipefail

token=$(curl -sSf -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=vetra-labs-workflows" | jq -r .value | tr -d '\r')
echo "::add-mask::$token" >&2
payload=$(printf '%s' "$token" | cut -d. -f2 | tr '_-' '/+' | tr -d '\r')
while [ $(( ${#payload} % 4 )) -ne 0 ]; do payload="$payload="; done
claims=$(jq -rn --arg p "$payload" '$p | @base64d' | tr -d '\r')

ref=$(jq -r '.job_workflow_ref // empty' <<<"$claims" | tr -d '\r')
sha=$(jq -r '.job_workflow_sha // empty' <<<"$claims" | tr -d '\r')
if [ -z "$ref" ] || ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  echo "::error::GitHub's identity token names no called workflow (job_workflow_ref, job_workflow_sha): call this workflow from another with 'uses:'."
  exit 1
fi
echo "repository=${ref%%/.github/*}"
echo "sha=$sha"
