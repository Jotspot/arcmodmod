#!/bin/bash
# Tests site/uninstall.sh in home folders of its own, with made-up apps and agents. Touches nothing outside them.
set -uo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/site/uninstall.sh"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
failed=0
id=company.thebrowser.Browser.mod
expect() { local what="$1"; shift; if "$@"; then echo "ok   $what"; else echo "FAIL $what"; sed 's/^/     | /' "$B/log"; failed=1; fi; }
not() { ! "$@"; }
app() { # app <path> <bundle id>
  mkdir -p "$1/Contents/MacOS"; plutil -create xml1 "$1/Contents/Info.plist"; plutil -insert CFBundleIdentifier -string "$2" "$1/Contents/Info.plist"
}
box() { # a home with ArcMod and Arc in it
  B="$root/$1"; H="$B/home"; L="$H/Library"
  mkdir -p "$H/.Trash" "$B/tmp" "$B/apps" "$B/bin" "$L/Preferences" "$L/Keychains" "$L/Application Support/"{Arc,ArcMod/"ArcMod Agents/agy/Library",ArcMod.backup-1} "$L/Caches/"{$id,ArcMod,Arc,company.thebrowser.Browser} "$L/WebKit/$id" "$L/HTTPStorages/$id"
  echo secret > "$L/Keychains/login.keychain-db"; echo arc > "$L/Application Support/Arc/StorableSidebar.json"; echo mine > "$L/Application Support/ArcMod/StorableSidebar.json"
  ln -s "$L/Keychains" "$L/Application Support/ArcMod/ArcMod Agents/agy/Library/Keychains"
  for each in $id company.thebrowser.Browser; do plutil -create xml1 "$L/Preferences/$each.plist"; done
  plutil -insert ArcModAgentToolsAdded -json '["claude","codex","other; touch '"$B"'/oops"]' "$L/Preferences/$id.plist"
  for each in claude codex agy; do printf '#!/bin/sh\necho "%s $*" >> "%s/agents"\n[ "%s" != codex ]\n' "$each" "$B" "$each" > "$B/bin/$each"; chmod +x "$B/bin/$each"; done
  app "$B/apps/ArcMod.app" $id; app "$B/apps/Arc.app" company.thebrowser.Browser; touch "$B/tmp/arcmod.log" "$B/tmp/other.log"; : > "$B/log"
}
uninstall() { env HOME="$H" TMPDIR="$B/tmp" ARCMOD_DEST="$B/apps" PATH="$B/bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash -s -- "$@" < "$script" > "$B/log" 2>&1; }
arc_untouched() { [ -d "$B/apps/Arc.app" ] && [ -f "$L/Application Support/Arc/StorableSidebar.json" ] && [ -f "$L/Preferences/company.thebrowser.Browser.plist" ] && [ -d "$L/Caches/company.thebrowser.Browser" ] && [ -d "$L/Caches/Arc" ] && [ -f "$L/Keychains/login.keychain-db" ]; }

box list; uninstall --dry-run
expect "listing changes nothing" test -d "$B/apps/ArcMod.app" -a -d "$L/Application Support/ArcMod" -a ! -e "$B/agents"
box all
mkdir -p "$H/.local/bin" "$H/.claude/skills" "$H/.agents/skills"
ln -s "$B/apps/ArcMod.app/Contents/Helpers/arcmod" "$H/.local/bin/arcmod"; ln -s /usr/bin/true "$H/.local/bin/arc"
ln -s "$B/apps/ArcMod.app/Contents/Resources/skills/arcmod" "$H/.claude/skills/arcmod"; ln -s "$B/elsewhere" "$H/.agents/skills/direct-browser-use"
uninstall --yes
expect "the arcmod command and skill are gone" test ! -L "$H/.local/bin/arcmod" -a ! -L "$H/.claude/skills/arcmod"
expect "links to something else stay" test -L "$H/.local/bin/arc" -a -L "$H/.agents/skills/direct-browser-use"
expect "it works" grep -q "is uninstalled" "$B/log"
expect "the app and its data are gone" test ! -e "$B/apps/ArcMod.app" -a ! -e "$L/Application Support/ArcMod" -a ! -e "$L/Caches/ArcMod" -a ! -e "$L/Caches/$id" -a ! -e "$L/Preferences/$id.plist" -a ! -e "$L/WebKit/$id" -a ! -e "$B/tmp/arcmod.log"
trashed="$(echo "$H/.Trash/"*)"
expect "all of it is in the Trash" test -d "$trashed/apps/ArcMod.app" -a -f "$trashed/Application Support/ArcMod/StorableSidebar.json" -a -d "$trashed/Caches/ArcMod" -a -d "$trashed/Caches/$id"
expect "Arc, the Keychain and other files are as they were" arc_untouched; expect "and other logs" test -f "$B/tmp/other.log"
expect "a copy of the data is left, and named" grep -q "ArcMod.backup-1" "$B/log"; expect "and still there" test -d "$L/Application Support/ArcMod.backup-1"
expect "the agents it was added to are asked, and no others" test "$(cat "$B/agents")" = "$(printf 'claude mcp remove -s user arcmod\ncodex mcp remove arcmod')" -a ! -e "$B/oops"
expect "and one that refuses is reported" grep -q "Run this yourself: codex mcp remove arcmod" "$B/log"
uninstall --yes; expect "a second time, there's nothing" grep -q "isn't on this Mac" "$B/log"
box keep; uninstall --yes --keep-data
expect "--keep-data takes only the app" test ! -e "$B/apps/ArcMod.app" -a -f "$L/Application Support/ArcMod/StorableSidebar.json" -a -f "$L/Preferences/$id.plist"
box other; plutil -replace CFBundleIdentifier -string com.example.other "$B/apps/ArcMod.app/Contents/Info.plist"; uninstall --yes
expect "another app with that name is left" test -d "$B/apps/ArcMod.app"
box wrong; not uninstall --everything; expect "an unknown option does nothing" test -d "$B/apps/ArcMod.app"
box open; (exec -a "$B/apps/ArcMod.app/Contents/MacOS/Arc" sleep 20) & open=$!; sleep 0.3; uninstall --yes
expect "while it's open, nothing is moved" test -d "$B/apps/ArcMod.app" -a -d "$L/Application Support/ArcMod"; expect "and it says so" grep -q "is open" "$B/log"
kill $open 2>/dev/null; wait $open 2>/dev/null
[ $failed = 0 ] && echo "All passed"
exit $failed
