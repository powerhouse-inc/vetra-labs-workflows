#!/usr/bin/env bash
# Tests describe-installers.sh against a bundle folder laid out as the
# desktop runner's Tauri build leaves it. Run: bash scripts/describe-installers.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/describe-installers.sh"
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }
expect() { # expect <description> <actual> <expected>
  if [ "$2" != "$3" ]; then fail "$1: got '$2', want '$3'"; fi
}
sum() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

# A bundle folder: every kind a build of the three systems makes, the release
# copies the runner makes when updates are on, and the .app directory.
bundle_fixture() { # bundle_fixture <dir> [skip-appimage-sig]
  local b="$1"
  mkdir -p "$b"/{nsis,deb,appimage,macos/App.app/Contents,dmg,release}
  printf 'windows installer' > "$b/nsis/App_1.0.1_x64-setup.exe"
  printf 'sig-nsis' > "$b/nsis/App_1.0.1_x64-setup.exe.sig"
  printf 'debian package' > "$b/deb/app_1.0.1_amd64.deb"
  printf 'appimage' > "$b/appimage/App 1.0.1.AppImage"
  if [ "${2:-}" != skip-appimage-sig ]; then printf 'sig-appimage\n' > "$b/appimage/App 1.0.1.AppImage.sig"; fi
  printf 'app archive' > "$b/macos/App.app.tar.gz"
  printf 'sig-app' > "$b/macos/App.app.tar.gz.sig"
  printf 'plist' > "$b/macos/App.app/Contents/Info.plist"
  printf 'disk image' > "$b/dmg/App_1.0.1_aarch64.dmg"
  cp "$b/nsis/App_1.0.1_x64-setup.exe" "$b/release/App_1.0.1_x64-setup.exe"
  cp "$b/deb/app_1.0.1_amd64.deb" "$b/release/app_1.0.1_amd64.deb"
  cp "$b/appimage/App 1.0.1.AppImage" "$b/release/App.1.0.1.AppImage"
}

# 1. A full bundle.
work=$(mktemp -d)
bundle_fixture "$work/bundle"
(cd "$work" && bash "$script" "$work/bundle" 1.0.1 "$work/out" > "$work/stdout" 2>&1)
expect "exit code" "$?" 0
json="$work/installers.json"
if [ ! -f "$json" ]; then
  fail "installers.json not written"
else
  expect "version" "$(jq -r .version "$json")" "1.0.1"
  expect "file count (release/ copies and the .app directory left out)" "$(jq '.files | length' "$json")" 5
  expect "kinds" "$(jq -r '[.files[].kind] | sort | join(",")' "$json")" "app-tarball,appimage,deb,dmg,nsis"
  expect "AppImage name, spaces as _" "$(jq -r '.files[] | select(.kind == "appimage") | .name' "$json")" "App_1.0.1.AppImage"
  [ -f "$work/out/App_1.0.1.AppImage" ] || fail "out/App_1.0.1.AppImage not copied"
  expect "nsis signature" "$(jq -r '.files[] | select(.kind == "nsis") | .signature' "$json")" "sig-nsis"
  expect "appimage signature, newline stripped" "$(jq -r '.files[] | select(.kind == "appimage") | .signature' "$json")" "sig-appimage"
  expect "app-tarball signature" "$(jq -r '.files[] | select(.kind == "app-tarball") | .signature' "$json")" "sig-app"
  expect "deb and dmg carry no signature" "$(jq '[.files[] | select(.kind == "deb" or .kind == "dmg") | has("signature")] | any' "$json")" "false"
  expect "systems" "$(jq -r '[.files[] | "\(.kind)=\(.os)"] | sort | join(",")' "$json")" "app-tarball=macos,appimage=linux,deb=linux,dmg=macos,nsis=windows"
  case "$(uname -m)" in x86_64|amd64) want_arch=x64 ;; arm64|aarch64) want_arch=arm64 ;; *) want_arch=unknown ;; esac
  expect "arch" "$(jq -r '[.files[].arch] | unique | join(",")' "$json")" "$want_arch"
  deb="$work/out/app_1.0.1_amd64.deb"
  expect "deb size" "$(jq -r '.files[] | select(.kind == "deb") | .size' "$json")" "$(wc -c < "$deb" | tr -d ' ')"
  expect "deb sha256" "$(jq -r '.files[] | select(.kind == "deb") | .sha256' "$json")" "$(sum "$deb")"
fi
rm -rf "$work"

# 2. An updater file without its .sig: refused, naming the file.
work=$(mktemp -d)
bundle_fixture "$work/bundle" skip-appimage-sig
(cd "$work" && bash "$script" "$work/bundle" 1.0.1 "$work/out" > "$work/stdout" 2>&1)
expect "exit code without a .sig" "$?" 1
grep -q "App 1.0.1.AppImage" "$work/stdout" || fail "the missing .sig's file is not named: $(cat "$work/stdout")"
rm -rf "$work"

# 3. No installer at all.
work=$(mktemp -d)
mkdir -p "$work/bundle"
(cd "$work" && bash "$script" "$work/bundle" 1.0.1 "$work/out" > "$work/stdout" 2>&1)
expect "exit code with no installer" "$?" 1
rm -rf "$work"

# 4. A product name with characters Labs refuses: the name becomes a plain file
#    name (letters, digits and ._+- only, starting with a letter or digit), the
#    same in installers.json and in out/.
work=$(mktemp -d)
mkdir -p "$work/bundle/appimage"
printf 'appimage' > "$work/bundle/appimage/Ärger App (beta) 1.0.1.AppImage"
printf 'sig' > "$work/bundle/appimage/Ärger App (beta) 1.0.1.AppImage.sig"
(cd "$work" && bash "$script" "$work/bundle" 1.0.1 "$work/out" > "$work/stdout" 2>&1)
expect "exit code with odd characters" "$?" 0
name=$(jq -r '.files[0].name' "$work/installers.json" 2>/dev/null)
expect "plain name" "$name" "rger_App__beta__1.0.1.AppImage"
[[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]{0,199}$ ]] || fail "'$name' is not a name Labs takes"
[ -f "$work/out/$name" ] || fail "out/$name not copied"
rm -rf "$work"

# 5. Windows: a native jq.exe ends its lines with CRLF. Nothing of the \r may
#    reach installers.json or the count check.
work=$(mktemp -d)
bundle_fixture "$work/bundle"
real_jq=$(command -v jq)
mkdir -p "$work/bin"
printf '#!/usr/bin/env bash\n"%s" "$@" | sed "s/\\$/\\r/"\nexit "${PIPESTATUS[0]}"\n' "$real_jq" > "$work/bin/jq"
chmod +x "$work/bin/jq"
(cd "$work" && PATH="$work/bin:$PATH" bash "$script" "$work/bundle" 1.0.1 "$work/out" > "$work/stdout" 2>&1)
expect "exit code with a CRLF jq" "$?" 0
if grep -q $'\r' "$work/installers.json" 2>/dev/null; then fail "installers.json holds a \\r"; fi
expect "file count with a CRLF jq" "$("$real_jq" '.files | length' "$work/installers.json" 2>/dev/null)" 5
expect "signature with a CRLF jq" "$("$real_jq" -r '.files[] | select(.kind == "nsis") | .signature' "$work/installers.json" 2>/dev/null)" "sig-nsis"
rm -rf "$work"

if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "describe-installers: all tests pass"
