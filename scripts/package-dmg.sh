#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_CONFIG="${1:-release}"
DMG_PATH="${SHIFT_DMG:-$ROOT_DIR/build/Atlas - Shift.dmg}"
APP="${SHIFT_OUTPUT:-$ROOT_DIR/build/Atlas - Shift.app}"

if [[ "$BUILD_CONFIG" != --prebuilt ]]; then
  "$ROOT_DIR/scripts/bundle-app.sh" "$BUILD_CONFIG"
fi
codesign --verify --deep --strict "$APP"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

ditto "$APP" "$STAGE_DIR/Atlas - Shift.app"
ln -s /Applications "$STAGE_DIR/Applications"

[[ "$DMG_PATH" == *.dmg ]] || exit 1
hdiutil create \
  -volname "Atlas - Shift" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

if [[ "${SIGN_IDENTITY:--}" != "-" ]]; then
  codesign --sign "$SIGN_IDENTITY" --timestamp "$DMG_PATH"
fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "Submitting DMG for notarisation using keychain profile: $NOTARY_PROFILE"
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
fi

hdiutil verify "$DMG_PATH" >/dev/null
echo "Created $DMG_PATH ($(du -h "$DMG_PATH" | awk '{print $1}'))"
