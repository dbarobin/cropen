#!/usr/bin/env bash
# Builds the release installers in build/out:
#   Cropen-<version>.dmg, Cropen-<version>.zip and SHA256SUMS.txt
#
# Signs ad hoc unless APPLE_SIGNING_IDENTITY names a Developer ID certificate in the keychain.
# With APPLE_ID, APPLE_PASSWORD and APPLE_TEAM_ID set too, it also notarizes.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(scripts/version.sh)"
identity="${APPLE_SIGNING_IDENTITY:--}"
out=build/out
app=build/release/Build/Products/Release/Cropen.app
rm -rf "$out"
mkdir -p "$out"

xcodegen generate --quiet
xcodebuild -project Cropen.xcodeproj -scheme Cropen -configuration Release -derivedDataPath build/release \
  -destination "generic/platform=macOS" CODE_SIGNING_ALLOWED=NO -quiet build

archs=" $(lipo -archs "$app/Contents/MacOS/Cropen") "
[[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]] || { echo "not universal:$archs" >&2; exit 1; }

options=(--force --options runtime --entitlements Config/Cropen.entitlements --sign "$identity")
[[ "$identity" == - ]] || options+=(--timestamp)
codesign "${options[@]}" "$app"
codesign --verify --deep --strict "$app"

notarize() {
  xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --password "$APPLE_PASSWORD" --team-id "$APPLE_TEAM_ID" --wait
}
notarizing=false
[[ "$identity" == - || -z "${APPLE_ID:-}" ]] || notarizing=true

if $notarizing; then
  ditto -c -k --keepParent "$app" build/notarize.zip
  notarize build/notarize.zip
  xcrun stapler staple "$app"
fi
ditto -c -k --keepParent "$app" "$out/Cropen-$version.zip"

# The layout is a ready-made .DS_Store, so that no Finder is needed to arrange the window.
# It belongs to a volume named "Cropen": see scripts/make-dmg-layout.sh.
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Cropen.app"
ln -s /Applications "$stage/Applications"
cp assets/dmg/background.tiff "$stage/.background.tiff"
cp assets/dmg/layout "$stage/.DS_Store"
hdiutil create -volname Cropen -srcfolder "$stage" -fs HFS+ -format UDZO -ov -quiet "$out/Cropen-$version.dmg"
if $notarizing; then
  codesign --sign "$identity" --timestamp "$out/Cropen-$version.dmg"
  notarize "$out/Cropen-$version.dmg"
  xcrun stapler staple "$out/Cropen-$version.dmg"
fi

(cd "$out" && shasum -a 256 Cropen-* > SHA256SUMS.txt && cat SHA256SUMS.txt)
