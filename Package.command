#!/bin/bash
# Produces installers in dist/:
#   Jockey-<version>.pkg  double-click installer that puts Jockey in /Applications
#   Jockey-<version>.dmg  disk image with Jockey and an Applications shortcut to drag onto
# Both are locally signed only; on other Macs, right-click → Open the first time.
set -euo pipefail
cd "$(dirname "$0")"
JOCKEY_NO_OPEN=1 bash ./Build.command
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Info.plist)
dist="$PWD/dist"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$dist" "$work/root" "$work/dmg"
ditto Jockey.app "$work/root/Jockey.app"

# .pkg: non-relocatable, so Installer always writes to /Applications instead of
# "upgrading" a copy it finds elsewhere (such as this build folder).
pkgbuild --analyze --root "$work/root" "$work/components.plist" >/dev/null
/usr/libexec/PlistBuddy -c "Add :0:BundleIsRelocatable bool false" "$work/components.plist"
pkgbuild --root "$work/root" --component-plist "$work/components.plist" \
    --identifier local.cove.ssh.pkg --version "$version.$build" \
    --install-location /Applications "$dist/Jockey-$version.pkg"

# .dmg: drag-to-install window.
ditto Jockey.app "$work/dmg/Jockey.app"
ln -s /Applications "$work/dmg/Applications"
rm -f "$dist/Jockey-$version.dmg"
hdiutil create -quiet -volname "Jockey $version" -srcfolder "$work/dmg" -ov -format UDZO "$dist/Jockey-$version.dmg"

echo "Created:"
ls -lh "$dist/Jockey-$version.pkg" "$dist/Jockey-$version.dmg"
