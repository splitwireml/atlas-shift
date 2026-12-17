#!/usr/bin/env bash
# Publish an existing signed draft, then request immediate tap synchronization.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:?Pass the draft version, without v}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
[[ "$version" == "$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)" ]] || {
  echo 'The draft version must match the checked-out release.' >&2; exit 1
}
repo=splitwireml/atlas-shift
url=$(gh workflow run release.yml --repo "$repo" --ref main -f version="$version" -f publish=true)
echo "$url"
[[ "$url" =~ /actions/runs/([0-9]+)$ ]] || { echo 'Check the release workflow in GitHub Actions.' >&2; exit 1; }
gh run watch "${BASH_REMATCH[1]}" --repo "$repo" --exit-status
./scripts/publish-cask.sh "$version"
