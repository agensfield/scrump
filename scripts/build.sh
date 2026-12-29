#!/bin/bash
# Build and sign scrump. Photos access follows the signature, so a stable identity keeps the permission across builds.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product scrump "$@"
binary="$(swift build -c release --show-bin-path "$@")/scrump"
identity="${SCRUMP_SIGNING_IDENTITY:--}"
options=(--force --sign "$identity" --identifier com.agensfield.scrump --entitlements Support/scrump.entitlements)
[ "$identity" = - ] || options+=(--options runtime --timestamp)
codesign "${options[@]}" "$binary"
mkdir -p dist && cp -f "$binary" dist/scrump
echo dist/scrump
