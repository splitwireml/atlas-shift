#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
release="$1"
[[ "$release" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
sum=$(shasum -a 256 "$2" | awk '{print $1}')
cask=Casks/atlas-shift.rb
if [[ "${3:-}" == --update ]]; then
  # Only the local packager writes. Verification in CI always reads the checked-in cask.
  ruby - "$cask" "$release" "$sum" <<'RUBY'
path, version, sha = ARGV
cask = File.read(path)
abort 'Missing cask version' unless cask.sub!(/^  version "\d+\.\d+\.\d+"$/, %Q(  version "#{version}"))
abort 'Missing cask checksum' unless cask.sub!(/^  sha256 "[a-f0-9]{64}"$/, %Q(  sha256 "#{sha}"))
File.write(path, cask) unless cask == File.read(path)
RUBY
fi
ruby -c "$cask"
grep -Fxq "  version \"$release\"" "$cask" && grep -Fxq "  sha256 \"$sum\"" "$cask" || {
  echo "Update $cask to version $release with SHA-256 $sum" >&2; exit 1
}
