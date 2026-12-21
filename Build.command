#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash ./Install-Compiler.command
# Command Line Tools without Xcode: the newest SDK lacks SwiftUI's macro plugin, so use an older one.
if ! find "$(xcode-select -p)" -name '*SwiftUIMacros*' 2>/dev/null | grep -q .; then
    for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk; do
        [[ -d "$sdk" ]] && export SDKROOT="$sdk"
    done
fi
echo "Testing Jockey…"
if find "$(xcode-select -p)" -name 'XCTest.framework' 2>/dev/null | grep -q .; then
    swift test
else
    echo "XCTest is not installed (Xcode is required); skipping tests."
fi
swift build -c release
bin="$(swift build -c release --show-bin-path)"
app="$PWD/Jockey.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Jockey" "$app/Contents/MacOS/Jockey"
for resource in "$bin"/*.bundle; do
    if [[ -d "$resource" ]]; then ditto "$resource" "$app/Contents/Resources/$(basename "$resource")"; fi
done
xcrun clang -O2 -Wall -mmacosx-version-min=13.0 Helpers/serial.c -o "$app/Contents/MacOS/JockeySerial"
codesign --force --sign - "$app/Contents/MacOS/JockeySerial"
# App icon: redraw only when the drawing code changes.
if [[ ! -f Resources/AppIcon.icns || Helpers/MakeIcon.swift -nt Resources/AppIcon.icns ]]; then
    iconset="$(mktemp -d)/AppIcon.iconset"
    swift Helpers/MakeIcon.swift "$iconset"
    mkdir -p Resources
    iconutil -c icns "$iconset" -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify "$app"
[[ -n "${JOCKEY_NO_OPEN:-}" ]] || open "$app"
