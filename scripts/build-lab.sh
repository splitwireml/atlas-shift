#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -m)" != arm64 ]]; then
    echo "Shift Lab currently bundles the Apple silicon runtime." >&2
    exit 1
fi
source scripts/pose-assets.sh
fetch astronaut.png 88431cd9653ccd539741b555fb0a46b61558b301d4110412b5bc28b5e3ea6cb5 \
    https://raw.githubusercontent.com/scikit-image/scikit-image/v0.24.0/skimage/data/astronaut.png

args=(--package-path Lab -c release --build-system native)
swift build "${args[@]}" --product ShiftLab
bin="$(swift build "${args[@]}" --show-bin-path)"
app="${SHIFT_LAB_OUTPUT:-$PWD/build/Shift Lab.app}"
dst="$app/Contents"
mkdir -p "$dst"/{MacOS,Frameworks,Resources}
cp "$bin/ShiftLab" "$dst/MacOS/"
copy_pose_assets "$dst"
cp "$cache/astronaut.png" Resources/AppIcon.icns "$dst/Resources/"
cp Resources/Info.plist "$dst/Info.plist"
plist="$dst/Info.plist"
plutil -replace CFBundleIdentifier -string com.atlas.shift.lab "$plist"
plutil -replace CFBundleExecutable -string ShiftLab "$plist"
plutil -replace CFBundleDisplayName -string "Shift Lab" "$plist"
plutil -replace CFBundleName -string "Shift Lab" "$plist"
plutil -replace LSUIElement -bool NO "$plist"
plutil -replace NSCameraUsageDescription -string "Compare posture estimates locally using the built-in camera. Frames remain in memory." "$plist"
codesign --force --sign - "$dst/Frameworks/libonnxruntime.1.23.2.dylib"
codesign --force --sign - --entitlements Resources/Shift.entitlements "$app"
codesign --verify --deep --strict "$app"
echo "Built $app"
if [[ "${1:-}" == --test ]]; then
    swiftc Lab/Sources/ShiftLab/Trial.swift Lab/Sources/ShiftLab/Inference/{Comparison,Imaging,Subject,Skeleton,SnapshotPolicy}.swift Lab/Tests/ShiftLabTests/ComparisonTests.swift -o "$cache/checks"
    "$cache/checks"
    "$dst/MacOS/ShiftLab" --smoke-test
fi
