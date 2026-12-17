#!/usr/bin/env bash
# Run the same trusted workflow as the scheduled job, using the maintainer's gh login.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:?Pass the published version, without v}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
[[ "$(gh api repos/splitwireml/atlas-shift/releases/latest --jq .tag_name)" == "v$version" ]] || {
  echo 'Only the latest public release can be sent to the tap.' >&2; exit 1
}
tap=splitwireml/homebrew-tap
url=$(gh workflow run sync-atlas-shift.yml --repo "$tap" --ref main)
echo "$url"
[[ "$url" =~ /actions/runs/([0-9]+)$ ]] || { echo 'Check the tap workflow in GitHub Actions.' >&2; exit 1; }
gh run watch "${BASH_REMATCH[1]}" --repo "$tap" --exit-status
