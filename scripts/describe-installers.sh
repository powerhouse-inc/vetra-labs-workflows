#!/usr/bin/env bash
# Describes a desktop build's installers as Vetra Labs records them, for the
# Release workflow's installers job.
#
#   describe-installers.sh <bundleDir> <version> <outDir>
#
# <bundleDir> is Tauri's bundle folder as the desktop runner leaves it
# (hosts/desktop/tauri-shell/target/release/bundle). Only its kind folders are
# read, one level deep: the runner also copies the release files into
# bundle/release/, which would describe each installer twice.
#
# Each installer is copied to <outDir> under a plain file name (every
# character Labs refuses as _), and ./installers.json gets { version, files:
# [{ name, size, sha256, os, arch, kind, signature? }] }. signature is the Tauri updater's .sig, present exactly
# for the kinds the updater installs (nsis, msi, app-tarball, appimage); Labs
# refuses those without it.
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: describe-installers.sh <bundleDir> <version> <outDir>" >&2
  exit 2
fi
bundle_dir=$1 version=$2 out_dir=$3

case "$(uname -m)" in
  x86_64|amd64) arch=x64 ;;
  arm64|aarch64) arch=arm64 ;;
  *) echo "::error::unknown processor $(uname -m)"; exit 1 ;;
esac
sum() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

mkdir -p "$out_dir"
files=$(mktemp)
trap 'rm -f "$files"' EXIT

for kind_dir in nsis msi dmg macos deb rpm appimage; do
  [ -d "$bundle_dir/$kind_dir" ] || continue
  while IFS= read -r -d '' path; do
    base=$(basename "$path")
    case "$base" in
      *-setup.exe)  os=windows kind=nsis ;;
      *.msi)        os=windows kind=msi ;;
      *.dmg)        os=macos   kind=dmg ;;
      *.app.tar.gz) os=macos   kind=app-tarball ;;
      *.deb)        os=linux   kind=deb ;;
      *.rpm)        os=linux   kind=rpm ;;
      *.AppImage)   os=linux   kind=appimage ;;
      *) continue ;;
    esac
    # A plain file name, as Labs takes one: letters, digits and ._+- only,
    # starting with a letter or digit, no "..".
    name=$(printf '%s' "$base" | LC_ALL=C tr -c 'A-Za-z0-9._+-' '_' | LC_ALL=C sed -E 's/^[^A-Za-z0-9]+//; s/[.][.]+/./g')
    cp "$path" "$out_dir/$name"
    signature=""
    case "$kind" in
      nsis|msi|app-tarball|appimage)
        if [ ! -f "$path.sig" ]; then
          echo "::error::$base has no $base.sig: is TAURI_SIGNING_PRIVATE_KEY set?"
          exit 1
        fi
        signature=$(tr -d '\r\n' < "$path.sig") ;;
    esac
    jq -nc --arg name "$name" --argjson size "$(wc -c < "$out_dir/$name" | tr -d ' \r')" \
      --arg sha256 "$(sum "$out_dir/$name")" --arg os "$os" --arg arch "$arch" --arg kind "$kind" \
      --arg signature "$signature" \
      '{name: $name, size: $size, sha256: $sha256, os: $os, arch: $arch, kind: $kind}
        + (if $signature == "" then {} else {signature: $signature} end)' | tr -d '\r' >> "$files"
  done < <(find "$bundle_dir/$kind_dir" -maxdepth 1 -type f -print0)
done

jq -s --arg version "$version" '{version: $version, files: .}' "$files" | tr -d '\r' > installers.json
if [ "$(jq '.files | length' installers.json | tr -d '\r')" = 0 ]; then
  echo "::error::no installer in $bundle_dir"
  exit 1
fi
jq -r '.files[] | "\(.name)  \(.size) bytes  \(.sha256)"' installers.json | tr -d '\r'
