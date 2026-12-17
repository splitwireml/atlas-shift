#!/usr/bin/env bash
# Build distributable artifacts on the release Mac. No GitHub credentials needed.
set -euo pipefail
cd "$(dirname "$0")/.."
repo="https://github.com/splitwireml/atlas-shift"
release=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
[[ "$release" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
dest="$PWD/dist/$release"
[[ ! -e "$dest" ]] || { echo "Move $dest aside or bump the version before packaging." >&2; exit 1; }

export SHIFT_OUTPUT="$PWD/build/distribution/Atlas - Shift.app"
export SHIFT_UPDATE_FEED="$repo/releases/latest/download/appcast.xml"
export SHIFT_UPDATE_PUBLIC_KEY="$(cat Resources/Sparkle.pub)"
export SHIFT_UNIVERSAL=1 SHIFT_UPDATES=1 SHIFT_SNAPSHOTS=1 SHIFT_PROFILE=0
source scripts/sparkle.sh
[[ "$("$sparkle/bin/generate_keys" --account "$account" -p)" == "$SHIFT_UPDATE_PUBLIC_KEY" ]] || {
  echo "The release signing key doesn't match Resources/Sparkle.pub." >&2
  exit 1
}
if [[ -n "${NOTARY_PROFILE:-}" && "${SIGN_IDENTITY:--}" == "-" ]]; then
  echo "Set SIGN_IDENTITY when notarizing." >&2; exit 1
fi
./scripts/bundle-app.sh release
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
zip="Atlas-Shift-$release-macos.zip"
dmg="Atlas-Shift.dmg"
archive() {
  ditto -c -k --keepParent --sequesterRsrc "$SHIFT_OUTPUT" "$stage/$zip"
}
archive
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$stage/$zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$SHIFT_OUTPUT"
  rm "$stage/$zip"
  archive
fi

# Only the ZIP is an update. Sign it and the feed before staging the DMG.
"$sparkle/bin/generate_appcast" --account "$account" --maximum-deltas 0 \
  --download-url-prefix "$repo/releases/download/v$release/" "$stage"
SHIFT_DMG="$stage/$dmg" ./scripts/package-dmg.sh --prebuilt
(
  cd "$stage"
  for asset in "$zip" "$dmg"; do
    shasum -a 256 "$asset" > "$asset.sha256"
  done
)
./scripts/verify-release.sh "$stage"
mv "$stage" "$dest"
./scripts/check-cask.sh "$release" "$dest/$zip" --update
echo "Ready for review at $dest"
