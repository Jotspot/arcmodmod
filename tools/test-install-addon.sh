#!/bin/bash
# Tests the add-on's installer on scratch copies; opens nothing, publishes nothing, leaves /Applications alone.
#   bun tools/build-addon.ts … --out <addon> --keep <apps>      first
#   tools/test-install-addon.sh <addon> <apps> <upstream's ArcMod-arm64.dmg>
# They run in UTF-8, as in Terminal: there, macOS's bash takes the first byte of "…" as part of a name right before it ("$BASE…").
# Each case has its own home, temporary and Applications folder, so they run side by side. Needs about 3 GB for a moment.
set -uo pipefail
addon="$(cd "$1" && pwd)"; apps="$(cd "$2" && pwd)"; dmg="$(cd "$(dirname "$3")" && pwd)/$(basename "$3")"
root="$(mktemp -d "$(dirname "$apps")/install-test.XXXXXX")"
trap 'rm -rf "$root"' EXIT
exe=Contents/MacOS/Arc

box() { # box <name> [app to start with]
  B="$root/$1"; mkdir -p "$B/home/.Trash" "$B/tmp" "$B/dest"; A="$B/dest/ArcMod.app"
  [ -z "${2:-}" ] || cp -cRp "$2" "$A"
}
install() { # install <script> <base address> [NAME=value…]
  local script="$1" base="$2"; shift 2
  env LC_ALL=en_US.UTF-8 HOME="$B/home" TMPDIR="$B/tmp" ARCMOD_DEST="$B/dest" ARCMOD_NO_OPEN=1 ARCMOD_BASE_URL="$base" ARCMOD_ADDON_URL="file://$addon/addon.tar.xz" "$@" /bin/bash < "$script" > "$B/log" 2>&1
}
bad() { echo "  $*"; sed 's/^/    | /' "$B/log" | tail -5; failed=1; }
expect() { local why="$1"; shift; "$@" || bad "$why"; }
said() { grep -q "$1" "$B/log"; }
tidy() { [ -z "$(ls -A "$B/tmp")" ] && [ "$(ls -A "$B/dest" | grep -vxc ArcMod.app)" = 0 ]; }
code() { head -c "$(sed -n 's/^CODE_END="\(.*\)"/\1/p' "$addon/install.sh")" "$1/$exe" | tail -c +"$(($(sed -n 's/^CODE_START="\(.*\)"/\1/p' "$addon/install.sh") + 1))" | shasum | cut -d' ' -f1; }
info() { plutil -extract "$2" raw "$1/Contents/Info.plist" 2>/dev/null; }
# The same app as build-addon.ts made, apart from the signature and what the installer keeps to undo its changes.
like_finished() {
  local different
  different="$(diff -rq --no-dereference "$A" "$apps/finished/ArcMod.app" 2>&1 | grep -v -e "/$exe and " -e '/ArcMod.app/Contents/_CodeSignature/CodeResources and ' -e ': arcmod-addon$')"
  [ -z "$different" ] || { echo "$different" | head -5; return 1; }
  [ "$(code "$A")" = "$(code "$apps/finished/ArcMod.app")" ] && codesign --verify --deep --strict "$A" && ! xattr -r "$A" | grep -q com.apple.quarantine
}
untouched() { cmp -s "$A/$exe" "$apps/original/ArcMod.app/$exe" && [ -z "$(info "$A" ArcModAddonVersion)" ] && [ -z "$(ls -A "$B/home/.Trash")" ] && tidy; }

fresh() {
  box fresh; install "$addon/install.sh" "file://$dmg" || bad "failed"
  expect "isn't the app that was built" like_finished; expect "left files behind" tidy
}
over_upstream_then_update() {
  box over "$apps/original/ArcMod.app"; install "$addon/install.sh" file:///nowhere || bad "failed, or wanted the DMG"
  expect "isn't the app that was built" like_finished; expect "the old app isn't in the Trash" test -n "$(ls -A "$B/home/.Trash")"
  # A made-up next release with one patch fewer, through the script behind the Update button, on an app with a chosen icon.
  local next="$B/next" pack="$B/pack" keep patched now; now="$(info "$A" ArcModAddonVersion)"
  mkdir "$next" "$pack"; tar -xJf "$addon/addon.tar.xz" -C "$pack"
  sed -i '' '$d' "$pack/ranges"; keep="$(awk '{ n += $2 } END { print n }' "$pack/ranges")"
  for part in original patched; do head -c "$keep" "$pack/$part" > "$pack/part"; mv "$pack/part" "$pack/$part"; done
  awk -F'\t' -v OFS='\t' '$1 == "ArcModAddonVersion" { $3 = "v99.0.0" } 1' "$pack/info" > "$pack/part"; mv "$pack/part" "$pack/info"
  tar -czf "$next/addon" -C "$pack" .
  cp -c "$apps/original/ArcMod.app/$exe" "$B/exe"
  local at=0 offset length; while read -r offset length; do dd if="$pack/patched" of="$B/exe" bs=1 skip=$at seek="$offset" count="$length" conv=notrunc 2>/dev/null; at=$((at + length)); done < "$pack/ranges"
  mkdir -p "$B/fake/Contents/MacOS"; mv "$B/exe" "$B/fake/$exe"
  local start end; start="$(sed -n 's/^CODE_START="\(.*\)"/\1/p' "$addon/install.sh")"; end="$(sed -n 's/^CODE_END="\(.*\)"/\1/p' "$addon/install.sh")"
  patched="$(head -c "$end" "$B/fake/$exe" | tail -c +"$((start + 1))" | shasum -a 256 | cut -d' ' -f1)"
  sed -e "s/^PATCHED_SHA=.*/PATCHED_SHA=\"$patched\"/" -e "s/^ADDON_SHA=.*/ADDON_SHA=\"$(shasum -a 256 "$next/addon" | cut -d' ' -f1)\"/" "$addon/install.sh" > "$next/install.sh"
  # an icon chosen in Settings: a file, and the folder's flag for it
  echo chosen > "$A/Icon"$'\r'; xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$A"
  # As in the background: quiet, for when ArcMod is quit, and after one that the Mac cut off.
  mkdir "$B/dest/.ArcMod-update.1.app"; touch "$B/home/later"
  sleep 25 & local pid=$!
  install "$A/Contents/Resources/arcmod-addon-install.sh" file:///nowhere ARCMOD_ADDON_URL="file://$next/addon" ARCMOD_INSTALLER_URL="file://$next/install.sh" ARCMOD_TAG=v99.0.0 ARCMOD_UPDATE_PID=$pid ARCMOD_APP="$A" ARCMOD_QUIET=1 ARCMOD_LATER="$B/home/later" & local job=$!
  for _ in $(seq 1 100); do said ARCMOD-UPDATE-READY && break; sleep 0.2; done
  expect "wasn't ready while ArcMod was open" said ARCMOD-UPDATE-READY
  expect "changed the app while ArcMod was open" test "$(info "$A" ArcModAddonVersion)" = "$now"
  kill $pid 2>/dev/null; wait $pid 2>/dev/null; wait $job || bad "the update failed"
  expect "would open ArcMod after it was quit" test ! -e "$B/home/later"
  expect "not on the next version" test "$(info "$A" ArcModAddonVersion)" = v99.0.0
  expect "a dropped patch is still there" test "$(code "$A")" = "$(code "$B/fake")"
  expect "the chosen icon is gone" grep -q chosen "$A/Icon"$'\r'
  expect "the app isn't marked as having an icon" test "$(xattr -px com.apple.FinderInfo "$A" | tr -d ' \n' | cut -c17-20)" = 0400
  rm "$A/Icon"$'\r'; xattr -d com.apple.FinderInfo "$A" # which a strict check doesn't allow
  expect "the update's signature is bad" codesign --verify --deep --strict "$A"; expect "left files behind" tidy
}
changed_app_needs_the_dmg() {
  box changed "$apps/original/ArcMod.app"; echo x >> "$A/Contents/Resources/AppIcon.icns"
  install "$addon/install.sh" file:///nowhere && bad "used an app that isn't upstream's"
  expect "changed the app" untouched
}
wrong_checksum() {
  box checksum "$apps/original/ArcMod.app"; echo junk > "$B/junk"
  install "$addon/install.sh" file:///nowhere ARCMOD_ADDON_URL="file://$B/junk" && bad "took a bad add-on"
  expect "didn't say why" said "doesn't match its checksum"; expect "changed the app" untouched
  rm -rf "$A"; install "$addon/install.sh" "file://$B/junk" && bad "took a bad DMG"
  expect "installed something" test ! -e "$A"; expect "left files behind" tidy
}
newer_profile() {
  box newer "$apps/original/ArcMod.app"; mkdir -p "$B/home/Library/Application Support/ArcMod/User Data"
  printf 999.0.1.2 > "$B/home/Library/Application Support/ArcMod/User Data/Last Version"
  install "$addon/install.sh" file:///nowhere && bad "went back to an older engine"
  expect "didn't say why" said "newer browser engine"; expect "changed the app" untouched
}
while_running() {
  box running "$apps/original/ArcMod.app"; (exec -a "$A/$exe" sleep 20) & local pid=$!; sleep 0.3
  install "$addon/install.sh" file:///nowhere && bad "replaced a running app"
  kill $pid; wait $pid 2>/dev/null; expect "didn't say why" said "Quit ArcMod first"; expect "changed the app" untouched
}
cut_off() {
  box cut "$apps/original/ArcMod.app"; head -c "$(($(wc -c < "$addon/install.sh") - 6))" "$addon/install.sh" > "$B/part"
  install "$B/part" file:///nowhere; expect "a cut-off script did something" untouched
}

cancelled() {
  box cancelled "$apps/original/ArcMod.app"; mkfifo "$B/slow"
  sleep 30 & local pid=$!
  # The add-on comes through a pipe nobody writes to, so the download is still going when Cancel is pressed.
  ln "$addon/install.sh" "$B/install.sh" 2>/dev/null || cp "$addon/install.sh" "$B/install.sh"
  sed -e "s#__REPO__#x/y#g" "$(dirname "$0")/../site/addon-update.sh" > "$B/update.sh"
  env LC_ALL=en_US.UTF-8 HOME="$B/home" TMPDIR="$B/tmp" ARCMOD_NO_OPEN=1 ARCMOD_TAG=v9.9.9 ARCMOD_UPDATE_PID=$pid ARCMOD_APP="$A" ARCMOD_INSTALLER_URL="file://$B/install.sh" ARCMOD_ADDON_URL="file://$B/slow" /bin/bash "$B/update.sh" > "$B/log" 2>&1 & local job=$!
  for _ in $(seq 1 50); do said "Downloading the tweaks" && break; sleep 0.1; done
  local before=$SECONDS; kill $job; wait $job 2>/dev/null
  expect "took too long to stop" test $((SECONDS - before)) -le 5
  expect "didn't say it was cancelled" said ARCMOD-UPDATE-CANCELLED; said ARCMOD-UPDATE-FAILED && bad "called it a failure"
  kill $pid 2>/dev/null; expect "changed the app" untouched
}

cases=(cancelled fresh over_upstream_then_update changed_app_needs_the_dmg wrong_checksum newer_profile while_running cut_off)
for case in "${cases[@]}"; do ( failed=""; "$case" > "$root/$case.out" 2>&1; [ -z "$failed" ]; echo $? > "$root/$case.status" ) & done
wait
status=0
for case in "${cases[@]}"; do
  if [ "$(cat "$root/$case.status")" = 0 ]; then echo "ok      $case"; else echo "FAILED  $case"; status=1; fi
  cat "$root/$case.out"
done
exit $status
