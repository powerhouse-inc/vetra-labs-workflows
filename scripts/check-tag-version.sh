#!/usr/bin/env bash
# Checks that the checked-out tag's package.json names the version a run was
# started for, for the Release workflow's installers job.
#
#   check-tag-version.sh <version>
#
# The desktop app takes its version from package.json, and Labs files the
# installers under the version the run names and never replaces one: a tag
# whose package.json says another version would attach a build that calls
# itself something else, and installed apps would be offered it again and
# again.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: check-tag-version.sh <version>" >&2
  exit 2
fi
version=$1
in_package=$(jq -r '.version // empty' package.json | tr -d '\r')
if [ "$in_package" != "$version" ]; then
  echo "::error::Tag v$version holds package.json version '$in_package', not $version: tag the commit that sets the version."
  exit 1
fi
echo "package.json at v$version says $version"
