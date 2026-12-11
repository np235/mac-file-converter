#!/bin/zsh
# Builds the app and puts it in the Applications folder (/Applications).
# Finder's right-click "Convert with Converter" needs this.
set -euo pipefail
cd "${0:A:h}/.."

scripts/build-app.sh
target="/Applications/Converter.app"
old="$HOME/Applications/Converter.app"
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# Everyone shares /Applications, so never replace a different app of the same name.
ours() { [[ "$(defaults read "$1/Contents/Info" CFBundleIdentifier 2>/dev/null)" == "local.converter.app" ]] }
if [[ -e "$target" ]] && ! ours "$target"; then
    echo "$target is a different app. Nothing was changed." >&2
    exit 1
fi

pkill -x Converter 2>/dev/null && sleep 1 || true
rm -rf "$target"
ditto build/Converter.app "$target"
# Older versions were installed in the home folder. Keep only one copy.
if ours "$old"; then
    "$lsregister" -u "$old" 2>/dev/null || true
    rm -rf "$old"
fi
# Only the installed copy should be offered by Finder.
"$lsregister" -u "$PWD/build/Converter.app" 2>/dev/null || true
# A fresh date makes macOS notice a changed icon.
touch "$target"
"$lsregister" -f "$target"
/System/Library/CoreServices/pbs -update
open "$target"
echo "Installed $target"
