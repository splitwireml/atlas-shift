#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_CONFIG="${1:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

cd "$ROOT_DIR"

if [[ ! -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  "$ROOT_DIR/scripts/generate-icns.sh"
fi

export SHIFT_SNAPSHOTS="${SHIFT_SNAPSHOTS:-$([[ "$(uname -m)" == arm64 ]] && echo 1 || echo 0)}"
if [[ "$SHIFT_SNAPSHOTS" == 1 ]]; then
  source scripts/pose-assets.sh
fi
export SHIFT_UPDATES="${SHIFT_UPDATES:-1}"
if [[ "${SHIFT_PROFILE:-0}" == 1 ]]; then SHIFT_UPDATES=0; fi
if [[ "$SHIFT_UPDATES" == 1 ]]; then
  source scripts/sparkle.sh
fi
args=(-c "$BUILD_CONFIG" --build-system native)
if [[ "${SHIFT_PROFILE:-0}" == 1 && ("$SHIFT_SNAPSHOTS" != 1 || -z "${SHIFT_OUTPUT:-}") ]]; then
  echo "Profiling requires the models and a separate SHIFT_OUTPUT app." >&2
  exit 1
fi

echo "Building Atlas - Shift ($BUILD_CONFIG)..."
swift build "${args[@]}" --product Shift

BIN_PATH="$(swift build "${args[@]}" --show-bin-path)/Shift"
APP_DIR="${SHIFT_OUTPUT:-$ROOT_DIR/build/Atlas - Shift.app}"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

[[ "$APP_DIR" == *.app ]] || { echo "Expected a .app output" >&2; exit 1; }
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ "${SHIFT_UNIVERSAL:-0}" == 1 ]]; then
  [[ "$(uname -m)" == arm64 ]] || { echo "Build universal releases on Apple silicon." >&2; exit 1; }
  # The bundled ONNX runtime is ARM-only. The Intel slice uses Vision.
  SHIFT_SNAPSHOTS=0 swift build "${args[@]}" --arch x86_64 --product Shift
  intel="$(SHIFT_SNAPSHOTS=0 swift build "${args[@]}" --arch x86_64 --show-bin-path)/Shift"
  lipo -create "$BIN_PATH" "$intel" -output "$MACOS_DIR/Shift"
  strip -S "$MACOS_DIR/Shift"
else
  cp "$BIN_PATH" "$MACOS_DIR/Shift"
fi
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
cp "$ROOT_DIR/Resources/shift-icon.svg" "$RESOURCES_DIR/shift-icon.svg"
cp "$ROOT_DIR/Resources/shift-menubar-icon.svg" "$RESOURCES_DIR/shift-menubar-icon.svg"

chmod +x "$MACOS_DIR/Shift"
if [[ "$SHIFT_SNAPSHOTS" == 1 ]]; then
  copy_pose_assets "$CONTENTS_DIR"
  if [[ "${SHIFT_PROFILE:-0}" == 1 ]]; then
    fetch astronaut.png 88431cd9653ccd539741b555fb0a46b61558b301d4110412b5bc28b5e3ea6cb5 \
      https://raw.githubusercontent.com/scikit-image/scikit-image/v0.24.0/skimage/data/astronaut.png
    cp "$cache/astronaut.png" "$RESOURCES_DIR/"
    plutil -replace CFBundleIdentifier -string com.atlas.shift.profile "$CONTENTS_DIR/Info.plist"
  fi
  codesign --force --options runtime --sign "$SIGN_IDENTITY" "$CONTENTS_DIR/Frameworks/libonnxruntime.1.23.2.dylib"
fi

if [[ -n "${SHIFT_BUILD:-}" ]]; then
  [[ "$SHIFT_BUILD" =~ ^[1-9][0-9]*$ ]] || { echo "Expected a positive integer build number" >&2; exit 1; }
  plutil -replace CFBundleVersion -string "$SHIFT_BUILD" "$CONTENTS_DIR/Info.plist"
fi
entitlements=$(mktemp)
trap 'rm -f "$entitlements"' EXIT
cp "$ROOT_DIR/Resources/Shift.entitlements" "$entitlements"
if [[ "$SHIFT_UPDATES" == 1 ]]; then
  embed_updates "$CONTENTS_DIR" "$entitlements"
fi

echo "Signing Atlas - Shift.app with identity: $SIGN_IDENTITY"
# A local ad-hoc signature has no team ID for library validation. Use
# sandboxed local signing as in the Lab. Keep hardened runtime for distribution.
sign_args=(--force --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" || ( "$SHIFT_SNAPSHOTS" != 1 && "$SHIFT_UPDATES" != 1 ) ]]; then
  sign_args+=(--options runtime)
fi
codesign "${sign_args[@]}" \
  --entitlements "$entitlements" \
  "$APP_DIR"

echo "Verifying bundle..."
codesign --verify --deep --strict "$APP_DIR"
SIZE_KB=$(du -sk "$APP_DIR" | awk '{print $1}')
SIZE_MB=$(awk "BEGIN {printf \"%.2f\", $SIZE_KB / 1024.0}")
echo "Built $APP_DIR (${SIZE_MB} MB)"
