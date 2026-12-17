#!/usr/bin/env bash
# Only write the Shift cask, leaving the rest of the shared tap intact.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=splitwireml/atlas-shift
tap=splitwireml/homebrew-tap
path=Casks/atlas-shift.rb
version="${1:?Pass the published version, without v}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
[[ "$(gh api "repos/$repo/releases/latest" --jq .tag_name)" == "v$version" ]] || {
  echo 'Only the latest public release can be sent to the tap.' >&2; exit 1
}
zip="Atlas-Shift-$version-macos.zip"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
gh release download "v$version" -R "$repo" -p "$zip" -p "$zip.sha256" -D "$temp"
[[ "$(cd "$temp" && shasum -a 256 "$zip")" == "$(cat "$temp/$zip.sha256")" ]]
./scripts/check-cask.sh "$version" "$temp/$zip"
args=(-f "message=Update Atlas - Shift to $version" -f "content=$(base64 < "$path" | tr -d '\n')")
sha=$(gh api "repos/$tap/contents/Casks" --jq '.[] | select(.name == "atlas-shift.rb") | .sha')
if [[ -n "$sha" ]]; then
  if [[ "$sha" == "$(git hash-object "$path")" ]]; then
    echo "The tap already has this cask."
    exit 0
  fi
  args+=(-f "sha=$sha")
fi
gh api -X PUT "repos/$tap/contents/$path" "${args[@]}" --jq .commit.html_url
