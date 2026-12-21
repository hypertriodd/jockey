#!/bin/bash
# Builds Jockey if needed and installs it into /Applications so it appears in
# Launchpad, Spotlight and Finder like any other app.
#   bash Install.command            build (if needed) and install
#   bash Install.command --rebuild  always rebuild first
#   bash Install.command --uninstall
set -euo pipefail
cd "$(dirname "$0")"
dest="/Applications/Jockey.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

wait_for_quit() {
    while pgrep -qf "Jockey.app/Contents/MacOS/Jockey$"; do
        echo "Jockey is running. Quit it (⌘Q) to continue; open sessions would be closed. Waiting…"
        sleep 3
    done
}

if [[ "${1:-}" == "--uninstall" ]]; then
    wait_for_quit
    [[ -d "$dest" ]] && "$lsregister" -u "$dest" 2>/dev/null || true
    rm -rf "$dest"
    echo "Removed $dest. Preferences, Keychain items and sync folders were left untouched."
    exit 0
fi

if [[ "${1:-}" == "--rebuild" || ! -d Jockey.app ]] || [[ -n "$(find Sources Helpers Package.swift Info.plist -newer Jockey.app/Contents/MacOS/Jockey 2>/dev/null | head -1)" ]]; then
    echo "Building Jockey…"
    JOCKEY_NO_OPEN=1 bash ./Build.command
fi

wait_for_quit
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
rm -rf "$dest"
ditto Jockey.app "$dest"
codesign --verify "$dest"
"$lsregister" -f "$dest"
echo "Installed Jockey $version to $dest"
open "$dest"
