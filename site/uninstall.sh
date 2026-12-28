#!/bin/bash
# Takes ArcMod off this Mac, with everything it keeps here:
#   curl -fsSL https://github.com/Jotspot/arcmodmod/releases/latest/download/uninstall.sh | bash
# It lists what it found and asks first. Nothing is deleted: it all goes to the Trash, in one folder, so it can be put back.
#   --keep-data   only the app, its command and its entry in your agents' settings; tabs, history, notes and settings stay
#   --dry-run     only list
#   --yes         don't ask
# To pass one of these to the line above, end it with: bash -s -- --keep-data
# Arc itself, its data and its Keychain item ("Arc Safe Storage", which ArcMod shares) are never touched.
set -euo pipefail

ID="company.thebrowser.Browser.mod"
NAME="ArcMod"
keep=""; dry=""; yes=""
for option in "$@"; do
  case "$option" in
    --keep-data) keep=1 ;;
    --dry-run) dry=1 ;;
    --yes) yes=1 ;;
    *) echo "Unknown option: $option"; exit 2 ;;
  esac
done
[ -n "${HOME:-}" ] && [ -d "$HOME/Library" ] || { echo "There's no home folder to look in."; exit 1; }
library="$HOME/Library"

found=()
add() { if [ -e "$1" ] || [ -L "$1" ]; then found+=("$1"); fi; }
is_ours() { [ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null)" = "$ID" ]; }

for app in "${ARCMOD_DEST:-/Applications}/$NAME.app" "$HOME/Applications/$NAME.app"; do
  is_ours "$app" || continue
  if ps -axo command= | awk -v exe="$app/Contents/MacOS/Arc" '$0 == exe || index($0, exe " ") == 1 { found = 1 } END { exit !found }' && [ -z "$dry" ]; then
    echo "$NAME is open. Quit it, then run this again."
    exit 1
  fi
  add "$app"
done
settings="$library/Preferences/$ID.plist"
if [ -z "$keep" ]; then
  add "$library/Application Support/$NAME"
  add "$settings"
  add "$library/Caches/$ID"
  add "$library/Caches/$NAME"
  add "$library/HTTPStorages/$ID"
  add "$library/HTTPStorages/$ID.binarycookies"
  add "$library/WebKit/$ID"
  add "$library/Saved Application State/$ID.savedState"
fi

# The agents that ArcMod's own switch added its browser tools to, by its own list.
agents=()
count="$(plutil -extract ArcModAgentToolsAdded raw "$settings" 2>/dev/null || true)"
if [[ "$count" =~ ^[0-9]+$ ]]; then
  for ((i = 0; i < count; i++)); do
    agent="$(plutil -extract "ArcModAgentToolsAdded.$i" raw "$settings" 2>/dev/null || true)"
    case "$agent" in claude|codex|agy) agents+=("$agent") ;; esac
  done
fi

# The arcmod command and its skill are links into the app, in folders of commands and of the agents' skills. Links to anything else stay.
links=()
for app in ${found[@]+"${found[@]}"}; do
  case "$app" in *.app) ;; *) continue ;; esac
  for link in {/usr/local/bin,/opt/homebrew/bin,"$HOME/.local/bin"}/{arcmod,arc} "$HOME/.claude/skills/arcmod" "$HOME/.agents/skills/direct-browser-use" "$HOME/.codex/skills/arcmod"; do
    [ -L "$link" ] || continue
    case "$(readlink "$link")" in "$app/Contents/"*) links+=("$link") ;; esac
  done
done

if [ ${#found[@]} -eq 0 ] && [ ${#agents[@]} -eq 0 ]; then echo "$NAME isn't on this Mac."; exit 0; fi
echo "This moves to the Trash:"
for item in ${found[@]+"${found[@]}"}; do
  printf '  %6s  %s\n' "$(du -sh "$item" 2>/dev/null | cut -f1 | tr -d ' ')" "${item/#$HOME/~}"
done
for agent in ${agents[@]+"${agents[@]}"}; do echo "and takes ArcMod's browser tools out of $agent's settings"; done
for link in ${links[@]+"${links[@]}"}; do echo "and removes the link ${link/#$HOME/~}"; done
if [ -z "$keep" ]; then echo "That's everything in $NAME: its tabs, history, passwords, extensions, notes, Boosts and settings."; fi
[ -z "$dry" ] || exit 0

if [ -z "$yes" ]; then
  # Run through curl, this script is what's on the standard input, so the answer comes from the Terminal.
  { printf 'Go on? [y/N] ' > /dev/tty && read -r answer < /dev/tty; } 2>/dev/null || { echo "There's no Terminal to ask in. Add --yes to go on without asking."; exit 1; }
  case "$answer" in y|Y|yes|Yes|YES) ;; *) echo "Nothing was changed."; exit 0 ;; esac
fi

PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.bun/bin"
left=()
for agent in ${agents[@]+"${agents[@]}"}; do
  if [ "$agent" = claude ]; then remove=(claude mcp remove -s user arcmod); else remove=("$agent" mcp remove arcmod); fi
  "${remove[@]}" >/dev/null 2>&1 < /dev/null || left+=("${remove[*]}")
done

stuck=()
for link in ${links[@]+"${links[@]}"}; do rm -f "$link" 2>/dev/null || stuck+=("$link"); done

trash="$HOME/.Trash/$NAME, uninstalled $(date '+%Y-%m-%d %H.%M.%S')"
failed=()
if [ ${#found[@]} -gt 0 ]; then
  mkdir -p "$trash" || { echo "The Trash can't be written to, so nothing was moved."; exit 1; }
fi
for item in ${found[@]+"${found[@]}"}; do
  # With the folder it was in, since several have the same name. mv renames, so a link inside is moved and not followed.
  place="$trash/$(basename "$(dirname "$item")")"
  mkdir -p "$place"
  mv "$item" "$place/" 2>/dev/null || failed+=("$item")
done
# macOS keeps settings in memory and would write them back. It knows only the real home folder, so not from a test's.
if [ -z "$keep" ] && [ "$HOME" = "$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2>/dev/null | sed 's/^NFSHomeDirectory: //')" ]; then
  defaults delete "$ID" >/dev/null 2>&1 || true
fi
# Its log and unfinished work, in this user's own temporary folder.
if [ -n "${TMPDIR:-}" ]; then rm -rf "${TMPDIR%/}"/arcmod.log "${TMPDIR%/}"/arcmod-update-*.log "${TMPDIR%/}"/ArcModWarm-*; fi

for item in ${failed[@]+"${failed[@]}"}; do echo "Couldn't be moved: ${item/#$HOME/~}"; done
for link in ${stuck[@]+"${stuck[@]}"}; do echo "That link is in a folder this can't change. Run this yourself: sudo rm $link"; done
for command in ${left[@]+"${left[@]}"}; do echo "Couldn't change your agent's settings. Run this yourself: $command"; done
if [ ${#failed[@]} -gt 0 ]; then exit 1; fi
echo "$NAME is uninstalled. To be rid of it for good, empty the Trash."
if [ -z "$keep" ]; then
  shopt -s nullglob
  for other in "$library/Application Support/$NAME".* "$library/Application Support/$NAME"[A-Z]*; do echo "Left alone, as it may be a copy you made: ${other/#$HOME/~}"; done
fi
