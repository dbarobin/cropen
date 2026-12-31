#!/usr/bin/env bash
# Draws assets/logo into every size of the app icon. Needs librsvg: brew install librsvg
set -euo pipefail
cd "$(dirname "$0")/.."
set_=App/Resources/Assets.xcassets/AppIcon.appiconset
mkdir -p "$set_"
images=()
for points in 16 32 128 256 512; do
  for scale in 1 2; do
    pixels=$((points * scale))
    name="icon_${points}x${points}$([[ $scale == 2 ]] && echo @2x || true).png"
    # Few pixels need a simpler drawing.
    source=assets/logo/cropen.svg
    [[ $pixels -gt 32 ]] || source=assets/logo/cropen-small.svg
    [[ $pixels -gt 16 ]] || source=assets/logo/cropen-16.svg
    rsvg-convert -w "$pixels" -h "$pixels" "$source" -o "$set_/$name"
    images+=("{\"filename\":\"$name\",\"idiom\":\"mac\",\"scale\":\"${scale}x\",\"size\":\"${points}x${points}\"}")
  done
done
(IFS=,; echo "{\"images\":[${images[*]}],\"info\":{\"author\":\"xcode\",\"version\":1}}") | python3 -m json.tool > "$set_/Contents.json"
echo "Drew ${#images[@]} icons"
