#!/bin/bash
# Draws hero.webp and end.webp from art.html with Chrome (a throwaway profile, no window) and cwebp. The hero needs the browser
# window's screenshot as a PNG with its shadow: shots/.window.png, which isn't in the repository.
set -euo pipefail
cd "$(dirname "$0")"; work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
draw() {
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$work/$1" --no-first-run --hide-scrollbars --allow-file-access-from-files \
    --default-background-color=00000000 --window-size="$2" --screenshot="$work/$1.png" "file://$PWD/art.html?$1" 2>/dev/null
  cwebp -quiet -q 84 "$work/$1.png" -o "$1.webp"
}
draw hero 1600,1230 & draw end 1600,330 & wait
