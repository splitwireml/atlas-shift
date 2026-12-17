#!/usr/bin/env bash
# Verify using the public key in the checkout, without access to a signing key.
set -euo pipefail
cd "$(dirname "$0")/.."
release=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
dir="${1:-$PWD/dist/$release}"
dir="$(cd "$dir" && pwd)"
zip="Atlas-Shift-$release-macos.zip"
dmg="Atlas-Shift.dmg"
for asset in "$zip" "$dmg"; do
  [[ "$(cd "$dir" && shasum -a 256 "$asset")" == "$(cat "$dir/$asset.sha256")" ]] || {
    echo "Invalid checksum for $asset" >&2; exit 1
  }
done
swift scripts/VerifyRelease.swift "$dir" "$release"
temp=$(mktemp -d)
trap 'if [[ -d "$temp/disk/Atlas - Shift.app" ]]; then hdiutil detach "$temp/disk" >/dev/null; fi; rm -rf "$temp"' EXIT
ditto -x -k "$dir/$zip" "$temp"
app="$temp/Atlas - Shift.app"
codesign --verify --deep --strict "$app"
bin="$app/Contents/MacOS/Shift"
[[ "$("$bin" --version)" == "$release" ]]
archs=" $(lipo -archs "$bin") "
[[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]]
otool -arch arm64 -L "$bin" | grep -q libonnxruntime
if otool -arch x86_64 -L "$bin" | grep -q libonnxruntime; then exit 1; fi
for model in pose depth blazepose; do
  [[ -s "$app/Contents/Resources/$model.onnx" ]]
done
plist="$app/Contents/Info.plist"
[[ "$(plutil -extract SUFeedURL raw "$plist")" == "https://github.com/splitwireml/atlas-shift/releases/latest/download/appcast.xml" ]]
[[ "$(plutil -extract SUPublicEDKey raw "$plist")" == "$(cat Resources/Sparkle.pub)" ]]
for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion; do
  [[ "$(plutil -extract "$key" raw "$plist")" == "$(plutil -extract "$key" raw Resources/Info.plist)" ]]
done
hdiutil verify "$dir/$dmg" >/dev/null
hdiutil attach -readonly -nobrowse -mountpoint "$temp/disk" "$dir/$dmg" >/dev/null
[[ "$(readlink "$temp/disk/Applications")" == /Applications ]]
codesign --verify --deep --strict "$temp/disk/Atlas - Shift.app"
diff -qr --no-dereference "$app" "$temp/disk/Atlas - Shift.app"
echo "Verified the universal app, DMG, ZIP, checksums and signed update feed."
