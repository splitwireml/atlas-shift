#!/usr/bin/env bash
# Sign a disposable app and feed. Never read a real private key or update the user's app.
set -euo pipefail
cd "$(dirname "$0")/.."
unset SHIFT_UPDATE_FEED
SIGN_IDENTITY=-
source scripts/sparkle.sh
feed=http://127.0.0.1:48322/appcast.xml
local_feed=$feed
umask 077
work=$(mktemp -d "$PWD/build/update-check.XXXXXX")
cleanup() {
    if [[ -n "${server:-}" ]]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
swiftc -swift-version 6 -parse-as-library -D SHIFT_UPDATES -F "$sparkle" -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks -Xlinker -rpath -Xlinker "$sparkle" \
    Sources/ShiftApp/UpdateManager.swift Tests/UpdateSmoke/UpdateSmoke.swift -o "$work/smoke"
stage="$work/stage/Shift Check.app"
old="$work/old/Shift Check.app"
mkdir -p "$stage/Contents/Resources" "$stage/Contents/MacOS" "$work/feed"
cp "$work/smoke" "$stage/Contents/MacOS/Shift"
cp Resources/Info.plist "$stage/Contents/"
cp Resources/Shift.entitlements "$work/entitlements"
cp Resources/AppIcon.icns "$stage/Contents/Resources/"
plutil -replace CFBundleIdentifier -string com.atlas.shift.smoke "$stage/Contents/Info.plist"
plutil -replace CFBundleName -string 'Shift Check' "$stage/Contents/Info.plist"
plutil -replace CFBundleVersion -string 2 "$stage/Contents/Info.plist"
openssl rand -base64 32 >"$work/seed"
SHIFT_UPDATE_PUBLIC_KEY="$("$work/smoke" --public <"$work/seed")"
embed_updates "$stage/Contents" "$work/entitlements"
codesign --force --sign - --entitlements "$work/entitlements" "$stage"
ditto -c -k --keepParent --sequesterRsrc "$stage" "$work/feed/Shift-2.zip"
"$sparkle/bin/generate_appcast" --ed-key-file "$work/seed" --maximum-deltas 0 --download-url-prefix "${feed%/*}/" "$work/feed"
rm -f "$work/seed"
ditto "$stage" "$old"
plutil -replace CFBundleVersion -string 1 "$old/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string 0.1.0 "$old/Contents/Info.plist"
codesign --force --sign - --entitlements "$work/entitlements" "$old"
cp "$work/feed/appcast.xml" "$work/original.xml"
sed -i '' 's/<title>Shift/<title>Edited/' "$work/feed/appcast.xml"
cmp -s "$work/original.xml" "$work/feed/appcast.xml" && exit 1
python3 -m http.server 48322 --bind 127.0.0.1 -d "$work/feed" &
server=$!
sleep 0.5
kill -0 "$server"
"$old/Contents/MacOS/Shift" --expect-rejection
[[ "$(plutil -extract CFBundleVersion raw "$old/Contents/Info.plist")" == 1 ]]
mv "$work/original.xml" "$work/feed/appcast.xml"
"$old/Contents/MacOS/Shift"
for ((i=0; i<40; i++)); do
    sleep 0.5
    if [[ "$(plutil -extract CFBundleVersion raw "$old/Contents/Info.plist")" == 2 ]]; then
        codesign --verify --deep --strict "$old"
        echo "Installed build 2"
        "$old/Contents/MacOS/Shift" --disable
        "$old/Contents/MacOS/Shift" --manual
        exit 0
    fi
done
exit 1
