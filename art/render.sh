#!/bin/bash
# Draws the README's pictures from art.html with Chrome (a throwaway profile, no window) and cwebp.
set -euo pipefail
cd "$(dirname "$0")"; work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
draw() {
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$work/$1" --no-first-run --hide-scrollbars \
    --default-background-color=00000000 --window-size="$2" --screenshot="$work/$1.png" "file://$PWD/art.html?$1" 2>/dev/null
  cwebp -quiet -q 84 "$work/$1.png" -o "$1.webp"
}
draw hero 1600,900 & draw end 1600,380 & wait
for card in tidy peek media you; do draw "$card" 780,560 & done; wait
