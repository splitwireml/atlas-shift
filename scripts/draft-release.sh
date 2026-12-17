#!/usr/bin/env bash
# Upload only the five verified distribution assets. Publication is separate.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=splitwireml/atlas-shift
release=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
dir="$PWD/dist/$release"
zip="Atlas-Shift-$release-macos.zip"
[[ -z "$(git status --porcelain)" ]] || { echo 'Commit release changes first.' >&2; exit 1; }
commit=$(git rev-parse HEAD)
[[ "$(gh api "repos/$repo/commits/main" --jq .sha)" == "$commit" ]] || {
  echo "Push the release commit to main first." >&2; exit 1
}
./scripts/verify-release.sh
./scripts/check-cask.sh "$release" "$dir/$zip"
gh release create "v$release" --repo "$repo" --target "$commit" --draft \
  --title "Atlas - Shift v$release" --notes-file "releases/$release.md" \
  "$dir/$zip" "$dir/$zip.sha256" "$dir/Atlas-Shift.dmg" "$dir/Atlas-Shift.dmg.sha256" "$dir/appcast.xml"
