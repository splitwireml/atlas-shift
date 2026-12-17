#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
release="$1"
[[ "$release" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
sum=$(shasum -a 256 "$2" | awk '{print $1}')
cask=Casks/atlas-shift.rb
ruby -c "$cask"
grep -Fxq "  version \"$release\"" "$cask" && grep -Fxq "  sha256 \"$sum\"" "$cask" || {
  echo "Update $cask to version $release with SHA-256 $sum" >&2; exit 1
}
