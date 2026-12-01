#!/bin/zsh
# Builds the app and puts it in your Applications folder (~/Applications).
# Finder's right-click "Convert with Converter" needs this.
set -euo pipefail
cd "${0:A:h}/.."

scripts/build-app.sh
target="$HOME/Applications/Converter.app"
pkill -x Converter 2>/dev/null && sleep 1 || true
mkdir -p "$HOME/Applications"
rm -rf "$target"
ditto build/Converter.app "$target"
# Only the installed copy should be offered by Finder.
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$lsregister" -u "$PWD/build/Converter.app" 2>/dev/null || true
# A fresh date makes macOS notice a changed icon.
touch "$target"
"$lsregister" -f "$target"
/System/Library/CoreServices/pbs -update
open "$target"
echo "Installed $target"
