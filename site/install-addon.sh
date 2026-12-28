#!/bin/bash
# Installs ArcMod __BASE__ with the __REPO__ tweaks __RELEASE__:
#   curl -fsSL https://github.com/__REPO__/releases/latest/download/install.sh | bash
# tools/build-addon.ts fills in the names in capitals and makes the add-on. ArcMod itself comes from its own GitHub release;
# an installed ArcMod of the same version is used instead when every file in it checks out, so most updates only download the
# add-on. Everything happens in a copy, which is checked before it takes the old app's place. Based on site/install.sh.
#
# ArcMod's Update button gets here through Contents/Resources/arcmod-addon-install.sh, with ARCMOD_UPDATE_PID and ARCMOD_APP,
# and ARCMOD_QUIET for an update nobody asked for, which fails without an alert.
# For tests: ARCMOD_BASE_URL and ARCMOD_ADDON_URL (the checksums still count), ARCMOD_DEST and ARCMOD_NO_OPEN.
set -euo pipefail

BASE="__BASE__"
BASE_SHA="__BASE_SHA__"
ADDON_SHA="__ADDON_SHA__"
ENGINE_MAJOR="__ENGINE_MAJOR__"
# The part of Arc's executable that signing doesn't change, and its checksum before and after the add-on.
CODE_START="__CODE_START__"
CODE_END="__CODE_END__"
CODE_SHA="__CODE_SHA__"
PATCHED_SHA="__PATCHED_SHA__"
base_url="${ARCMOD_BASE_URL:-https://github.com/CryogenicPlanet/arc/releases/download/$BASE/ArcMod-arm64.dmg}"
addon_url="${ARCMOD_ADDON_URL:-https://github.com/__REPO__/releases/download/__RELEASE__/addon.tar.xz}"

updating="${ARCMOD_UPDATE_PID:-}"
work=""
mounted=""
lock=""
reported=""
failed=""    # fail has said why.
closed=""   # ArcMod has quit for the update, so a failure from here on reopens it.
new=""
app=""
stage="The download didn't finish. Check your connection and try again."

child=""   # the step that's running now, so a stop doesn't wait for it
# Runs a long step so that a signal is handled at once. Bash otherwise waits for the step to end first.
run() {
  local status=0
  "$@" &
  child=$!
  wait "$child" || status=$?
  child=""
  return "$status"
}
# Cancel in ArcMod sends SIGTERM. Whoever stopped it knows, so there's no alert.
stop() {
  trap '' TERM INT HUP
  [ -n "$child" ] && kill "$child" 2>/dev/null && wait "$child" 2>/dev/null || true
  child=""; reported=1; failed=1
  if [ -n "$updating" ]; then say "ARCMOD-UPDATE-CANCELLED"; else say "Stopped. Nothing was installed."; fi
  exit 143
}
# A download that can't connect, or gets less than 1 KB/s for 30 s, ends instead of waiting forever.
download() { run curl -fL --connect-timeout 20 --speed-limit 1000 --speed-time 30 --progress-bar "$@"; }

spinner=""
# spin <what's happening>: in a Terminal, says so with a spinner, because copying and signing take a while. hush stops it.
spin() {
  hush
  [ -t 2 ] || return 0
  (
    trap - EXIT
    trap 'exit 0' TERM
    frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    words=(Recombobulating "Reticulating tabs" "Buttering the sidebar" "Modding the mod" "Aging the cheese" "Consulting the cheese"
      "Untangling cookies" "Fluffing the gradients" "Polishing pixels" "Waking the robots" "Folding the folders" "Herding favicons")
    tick=0
    word=0
    while kill -0 $$ 2>/dev/null; do
      # A new word every two seconds or so, never the same one twice in a row.
      if [ $((tick % 20)) = 0 ]; then
        [ "$tick" = 0 ] && [ "$1" = "opening the tweaks" ] || word=$(((word + 1 + RANDOM % (${#words[@]} - 1)) % ${#words[@]}))
      fi
      printf '\r\033[K%s %s… (%s)' "${frames[$((tick % 10))]}" "${words[$word]}" "$1" >&2
      tick=$((tick + 1))
      sleep 0.1
    done
  ) &
  spinner=$!
}
hush() {
  [ -n "$spinner" ] || return 0
  kill "$spinner" 2>/dev/null || true
  wait "$spinner" 2>/dev/null || true
  spinner=""
  printf '\r\033[K' >&2
}
say() { hush; printf '%s\n' "$*"; }
launch() { [ -n "${ARCMOD_NO_OPEN:-}" ] || open "$app"; }
# Not after someone quit ArcMod to be done with it: the file says the update was left for then.
reopen() { if [ -n "${ARCMOD_LATER:-}" ] && [ -e "$ARCMOD_LATER" ]; then rm -f "$ARCMOD_LATER"; else launch; fi; }
report() {
  [ -n "$updating" ] && [ -z "$reported" ] || return 0
  reported=1
  say "ARCMOD-UPDATE-FAILED"
  if [ -z "${ARCMOD_NO_OPEN:-}${ARCMOD_QUIET:-}" ]; then
    osascript - "$1" >/dev/null 2>&1 <<'EOF' || true
on run argv
  display alert "ArcMod couldn't update" message (item 1 of argv)
end run
EOF
  fi
  if [ -n "$closed" ] && [ -d "$app" ]; then reopen || true; fi
}
fail() { failed=1; say "$*"; report "$*"; exit 1; }
cleanup() {
  local status=$?
  trap '' TERM INT HUP   # or a second Cancel would leave some of this behind
  hush
  [ -n "$mounted" ] && hdiutil detach -quiet "$mounted" 2>/dev/null || true
  [ -n "$new" ] && rm -rf "$new"
  [ -n "$work" ] && rm -rf "$work"
  [ -n "$lock" ] && [ "$(readlink "$lock" 2>/dev/null)" = "$$" ] && rm -f "$lock"
  if [ "$status" -ne 0 ]; then
    [ -n "$failed" ] || { say "$stage"; report "$stage"; }
  fi
  return 0
}

running() { ps -axo command= | awk -v exe="$app/Contents/MacOS/Arc" '$0 == exe || index($0, exe " ") == 1 { found = 1 } END { exit !found }'; }
sha() { shasum -a 256 "$1" | awk '{print $1}'; }
code_sha() { head -c "$CODE_END" "$1" | tail -c +"$((CODE_START + 1))" | shasum -a 256 | awk '{print $1}'; }
# put <ranges> <bytes> <executable>: each range is "offset length", its bytes follow each other in <bytes>.
put() {
  local offset length at=0
  while read -r offset length; do
    dd if="$2" of="$3" bs=1 skip="$at" seek="$offset" count="$length" conv=notrunc 2>/dev/null || return 1
    at=$((at + length))
  done < "$1"
}
# The icon chosen in Settings → Icon sits on the app's folder, which signing doesn't allow. It's put back once the app is signed.
strip() { rm -f "$1/Icon"$'\r' && xattr -cr "$1"; }

# An installed ArcMod of the right version, with an earlier add-on taken back out of its executable.
use_installed() {
  local exe="$new/Contents/MacOS/Arc" kept="$new/Contents/Resources/arcmod-addon"
  [ -d "$app" ] || return 1
  [ "$(plutil -extract ArcModVersion raw "$app/Contents/Info.plist" 2>/dev/null)" = "$BASE" ] || return 1
  cp -cRp "$app" "$new" 2>/dev/null || return 1
  strip "$new" || return 1
  if [ -f "$kept/ranges" ]; then put "$kept/ranges" "$kept/original" "$exe" || return 1; fi
  [ "$(code_sha "$exe")" = "$CODE_SHA" ] || return 1
  (cd "$new" && shasum -a 256 -c --status "$work/addon/base.sha256" 2>/dev/null) || return 1
}

download_base() {
  say "Downloading ArcMod ${BASE}…"
  download -o "$work/ArcMod.dmg" "$base_url"
  spin "checking the download"
  [ "$(sha "$work/ArcMod.dmg")" = "$BASE_SHA" ] || fail "ArcMod's download doesn't match its checksum, so nothing was installed."
  stage="ArcMod's disk image couldn't be opened, so nothing was installed."
  spin "opening ArcMod's disk image"
  mounted="$work/volume"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mounted" "$work/ArcMod.dmg"
  [ -d "$mounted/ArcMod.app" ] || fail "The disk image has no ArcMod.app, so nothing was installed."
  stage="Copying ArcMod failed, so nothing was changed. Is the disk full?"
  spin "copying ArcMod"
  run ditto --noqtn "$mounted/ArcMod.app" "$new"
  strip "$new"
  [ "$(code_sha "$new/Contents/MacOS/Arc")" = "$CODE_SHA" ] || fail "This ArcMod isn't the one the tweaks were made for, so nothing was installed."
}

add_tweaks() {
  local addon="$work/addon" exe="$new/Contents/MacOS/Arc" info="$new/Contents/Info.plist" kept="$new/Contents/Resources/arcmod-addon" path key type value
  stage="Adding the tweaks failed, so nothing was changed."
  spin "adding the tweaks"
  put "$addon/ranges" "$addon/patched" "$exe"
  [ "$(code_sha "$exe")" = "$PATCHED_SHA" ] || fail "$stage"
  while IFS= read -r path; do rm -rf "${new:?}/$path"; done < "$addon/removed"
  ditto "$addon/files" "$new"
  while IFS=$'\t' read -r key type value; do
    plutil -remove "$key" "$info" >/dev/null 2>&1 || true
    [ "$type" = remove ] || plutil -insert "$key" "-$type" "$value" "$info"
  done < "$addon/info"
  rm -rf "$kept"
  mkdir -p "$kept"
  cp "$addon/ranges" "$addon/original" "$kept/"
  # Signed here, for this Mac only: no certificate, and nothing to approve in Privacy & Security.
  spin "signing it for this Mac"
  codesign --force --sign - --timestamp=none "$new" 2>/dev/null
  spin "one last check"
  codesign --verify --deep --strict "$new" 2>/dev/null || fail "The finished app's signature didn't check out, so nothing was installed."
}

# The Dock keeps showing the icon the app has when it's put in place, so the chosen one has to be on it by then. Without it, ArcMod does this when it opens.
keep_icon() {
  local icon="$app/Icon"$'\r' flag
  [ -f "$icon" ] || return 0
  flag="$(xattr -px com.apple.FinderInfo "$app" 2>/dev/null | tr -d ' \n')" || return 0
  [ -n "$flag" ] || return 0
  cp -p "$icon" "$new/Icon"$'\r' 2>/dev/null || return 0
  xattr -d com.apple.quarantine "$new/Icon"$'\r' 2>/dev/null || true
  xattr -wx com.apple.FinderInfo "$flag" "$new" 2>/dev/null || rm -f "$new/Icon"$'\r'
}

# Two renames in the same folder: the old app is only moved aside, and comes back if the new one can't take its place.
swap() {
  local old=""
  stage="The new ArcMod couldn't be put in place, so the one you had is back where it was."
  if [ -e "$app" ]; then
    old="$(dirname "$app")/.ArcMod-old.$$.app"
    mv "$app" "$old"
  fi
  if ! mv "$new" "$app"; then
    [ -z "$old" ] || mv "$old" "$app"
    fail "$stage"
  fi
  new=""
  if [ -n "$old" ]; then
    if mv "$old" "$HOME/.Trash/ArcMod $(date +%Y-%m-%d\ %H.%M.%S).app" 2>/dev/null; then say "Moved the ArcMod you had to the Trash."
    else say "The ArcMod you had is still at $old."; fi
  fi
}

# One at a time. The lock is a link to its owner's process ID, so one left by an installer that was killed doesn't count.
take_lock() {
  local path="${TMPDIR:-/tmp}/arcmod-addon.owner" owner
  for _ in 1 2 3; do
    if ln -sh "$$" "$path" 2>/dev/null; then lock="$path"; return 0; fi
    owner="$(readlink "$path" 2>/dev/null || true)"
    if [ "$owner" != "$$" ]; then
      case "$(ps -ww -o command= -p "${owner:-0}" 2>/dev/null || true)" in *bash*) break ;; esac
    fi
    rm -f "$path"
  done
  fail "An install or update is already running."
}

main() {
  local dest last="$HOME/Library/Application Support/ArcMod/User Data/Last Version" major
  trap cleanup EXIT
  trap stop INT TERM HUP
  [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || fail "ArcMod needs a Mac with Apple Silicon."
  if [ -n "$updating" ]; then
    app="${ARCMOD_APP:?}"
    case "$app" in
      /Volumes/*|*/AppTranslocation/*) fail "ArcMod is running from its disk image or Downloads. Move it to Applications, open it from there, and update again." ;;
    esac
    [ -w "$(dirname "$app")" ] || fail "ArcMod's folder ($(dirname "$app")) can't be written to, so it can't be updated in place."
  else
    dest="${ARCMOD_DEST:-/Applications}"
    [ -w "$dest" ] || { dest="$HOME/Applications"; mkdir -p "$dest"; }
    app="$dest/ArcMod.app"
    running && fail "Quit ArcMod first, then run this again."
  fi
  # Chromium upgrades a profile in place, and an older one then drops what it can't read.
  if [ -f "$last" ]; then
    major="$(cut -d. -f1 < "$last" | tr -cd 0-9)"
    [ "${major:-0}" -le "$ENGINE_MAJOR" ] || fail "Your ArcMod data is from a newer browser engine ($major) than these tweaks have ($ENGINE_MAJOR), and opening it could lose data. Wait for their next release."
  fi
  take_lock
  # Left by an update that was cut off, as when the Mac shut down. With the lock, no other installer is using them.
  rm -rf "$(dirname "$app")"/.ArcMod-update.*.app
  work="$(mktemp -d)"
  new="$(dirname "$app")/.ArcMod-update.$$.app"

  say "Downloading the tweaks (__RELEASE__)…"
  download -o "$work/addon.tar.xz" "$addon_url"
  spin "opening the tweaks"
  [ "$(sha "$work/addon.tar.xz")" = "$ADDON_SHA" ] || fail "The tweaks' download doesn't match its checksum, so nothing was installed."
  mkdir "$work/addon"
  tar -xJf "$work/addon.tar.xz" -C "$work/addon"

  [ ! -d "$app" ] || spin "checking the ArcMod you have"
  if use_installed; then say "Using the ArcMod $BASE that's already here."
  else rm -rf "$new"; download_base; fi
  add_tweaks

  if [ -n "$updating" ]; then
    # The update is ready, so now ArcMod can close (it watches for this line). The user may leave it for when they
    # quit ArcMod themselves, so this waits up to a day. After that, nothing changes.
    say "ARCMOD-UPDATE-READY"
    for _ in $(seq 1 86400); do kill -0 "$updating" 2>/dev/null || break; sleep 1; done
    kill -0 "$updating" 2>/dev/null && fail "ArcMod stayed open, so the update wasn't installed."
    sleep 1
    # Quit during the download and opened again, for example.
    running && fail "ArcMod was opened while the update was on its way, so nothing was installed. Update again and leave it closed until it opens by itself."
    closed=1
  else
    running && fail "ArcMod was opened meanwhile, so nothing was changed. Quit it and run this again."
  fi
  trap '' TERM INT HUP   # nothing stops it halfway
  keep_icon
  swap
  if [ -z "$updating" ]; then
    say "Recombobulated. ArcMod is in $(dirname "$app"), and it's opening now."
    say "macOS will ask to let ArcMod use \"Arc Safe Storage\": choose Always Allow."
  fi
  reopen
}

# Last, so a download that's cut off runs nothing.
main
