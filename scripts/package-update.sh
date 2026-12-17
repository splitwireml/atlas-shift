#!/usr/bin/env bash
# Create a signed feed and ZIP without contacting a publishing service.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sparkle.sh
app="${SHIFT_OUTPUT:-$PWD/build/Atlas - Shift.app}"
plist="$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
[[ "$(plutil -extract SUFeedURL raw "$plist")" == "$feed" ]] || { echo 'Build with the same SHIFT_UPDATE_FEED first.' >&2; exit 1; }
[[ "$(plutil -extract SUPublicEDKey raw "$plist")" == "$("$sparkle/bin/generate_keys" --account "$account" -p)" ]] || { echo 'Signing key mismatch.' >&2; exit 1; }
build=$(plutil -extract CFBundleVersion raw "$plist")
[[ "$build" =~ ^[1-9][0-9]*$ ]] || exit 1
dest="${SHIFT_UPDATE_DIR:-$PWD/build/updates/${account##*.}}"
mkdir -p "$dest"
zip="$dest/Shift-$build.zip"
if [[ -e "$zip" ]]; then
    echo "Build $build already exists. Increase CFBundleVersion or set SHIFT_BUILD when bundling." >&2
    exit 1
fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto -c -k --keepParent --sequesterRsrc "$app" "$stage/update.zip"
mv "$stage/update.zip" "$zip"
"$sparkle/bin/generate_appcast" --account "$account" --maximum-deltas 0 --download-url-prefix "${feed%/*}/" "$dest"
echo "Prepared $dest/appcast.xml"
