#!/bin/bash
# ArcMod's Update button, in a build with the __REPO__ tweaks (Contents/Resources/arcmod-addon-install.sh). Every release has an
# installer that knows its own checksums (site/install-addon.sh), so this gets the new release's and runs it. ArcMod sets
# ARCMOD_TAG (the release it offered), ARCMOD_UPDATE_PID and ARCMOD_APP, and ARCMOD_QUIET when nobody asked for the update.
set -euo pipefail
tag="${ARCMOD_TAG:-}"
fail() {
  echo "$1"
  echo "ARCMOD-UPDATE-FAILED"
  [ -n "${ARCMOD_NO_OPEN:-}${ARCMOD_QUIET:-}" ] || osascript -e 'on run argv' -e 'display alert "ArcMod couldn'"'"'t update" message (item 1 of argv)' -e 'end run' "$1" >/dev/null 2>&1 || true
  exit 1
}
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Not a release: $tag"
script="$(mktemp)"
child=""
trap 'rm -f "$script"' EXIT
# Cancel in ArcMod: the installer tidies up after itself, so wait for it.
trap '[ -z "$child" ] || { kill "$child" 2>/dev/null; wait "$child"; }; exit 143' TERM INT HUP
run() { local status=0; "$@" & child=$!; wait "$child" || status=$?; child=""; return "$status"; }
run curl -fsSL --connect-timeout 20 --speed-limit 1000 --speed-time 30 -o "$script" "${ARCMOD_INSTALLER_URL:-https://github.com/__REPO__/releases/download/$tag/install.sh}" || fail "The download didn't finish. Check your connection and try again."
run /bin/bash "$script"
