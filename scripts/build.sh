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
# Swap the file in one step: overwriting a signed program while it runs makes macOS kill it.
mkdir -p dist && cp "$binary" dist/.scrump.new && mv -f dist/.scrump.new dist/scrump
echo dist/scrump
