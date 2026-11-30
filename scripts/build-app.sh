#!/bin/zsh
# Builds build/Converter.app with xcodebuild.
# Usage: scripts/build-app.sh [--open]
set -euo pipefail
cd "${0:A:h}/.."

xcodebuild -project Converter.xcodeproj -scheme Converter -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData \
    -quiet build

app="build/Converter.app"
rm -rf "$app"
ditto "build/DerivedData/Build/Products/Release/Converter.app" "$app"

echo "Built $app"
if [[ "${1:-}" == "--open" ]]; then
    # Quit a running copy so the new build is the one that opens.
    pkill -x Converter 2>/dev/null && sleep 1 || true
    open "$app"
fi
