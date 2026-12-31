#!/usr/bin/env bash
# Draws the installer background and arranges its window, after a change to assets/dmg/background.svg.
# The results are committed, so a release build needs none of these tools:
#   brew install librsvg && pip install dmgbuild
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

rsvg-convert -w 640 -h 400 assets/dmg/background.svg -o "$work/1x.png"
rsvg-convert -w 1280 -h 800 assets/dmg/background.svg -o "$work/2x.png"
tiffutil -cathidpicheck "$work/1x.png" "$work/2x.png" -out assets/dmg/background.tiff 2> /dev/null

mkdir "$work/Cropen.app"
cat > "$work/settings.py" <<PY
files = ["$work/Cropen.app"]
symlinks = {"Applications": "/Applications"}
background = "$PWD/assets/dmg/background.tiff"
window_rect = ((200, 160), (640, 428))
icon_locations = {"Cropen.app": (180, 190), "Applications": (460, 190)}
icon_size = 112
text_size = 13
format = "UDRO"
PY
dmgbuild -s "$work/settings.py" Cropen "$work/layout.dmg" > /dev/null
mkdir "$work/mount"
hdiutil attach "$work/layout.dmg" -mountpoint "$work/mount" -nobrowse -readonly -quiet
cp "$work/mount/.DS_Store" assets/dmg/layout
ls -A "$work/mount"
hdiutil detach "$work/mount" -quiet
