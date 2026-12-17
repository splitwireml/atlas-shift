#!/usr/bin/env bash
# Local development only. No external interfaces or user data.
set -euo pipefail
cd "$(dirname "$0")/.."
cd "${SHIFT_UPDATE_DIR:-build/updates/local}"
exec python3 -m http.server 48321 --bind 127.0.0.1
