#!/bin/bash
# Publishes Jockey to a local Homebrew tap (local/jockey) so it can be managed with brew:
#   bash Brew.command          build the .dmg and update the cask
#   brew install --cask local/jockey/jockey      first install
#   brew upgrade --cask jockey                   after bumping the version in Info.plist
#   brew reinstall --cask jockey                 after a rebuild at the same version
#   brew uninstall --cask jockey                 remove (add --zap to also delete settings)
# The cask points at dist/ in this folder, so keep this folder where it is.
set -euo pipefail
cd "$(dirname "$0")"
command -v brew >/dev/null || { echo "Homebrew is not installed: https://brew.sh"; exit 1; }

bash ./Package.command
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
dmg="$PWD/dist/Jockey-$version.dmg"
sha=$(shasum -a 256 "$dmg" | cut -d' ' -f1)

tap="$(brew --repository)/Library/Taps/local/homebrew-jockey"
[[ -d "$tap" ]] || brew tap-new --no-git -q local/jockey
# Our own local tap, holding only the cask written below.
brew trust local/jockey >/dev/null
mkdir -p "$tap/Casks"
cat > "$tap/Casks/jockey.rb" <<EOF
cask "jockey" do
  version "$version"
  sha256 "$sha"

  url "file://$PWD/dist/Jockey-#{version}.dmg"
  name "Jockey"
  desc "SSH, SFTP and serial console manager built from local source"
  homepage "file://$PWD"

  depends_on macos: ">= :ventura"

  app "Jockey.app"

  # Built and signed locally, not notarized: drop the download quarantine
  # so Gatekeeper opens it like the copy built in this folder.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/Jockey.app"], must_succeed: false
  end

  uninstall quit: "local.cove.ssh"

  zap trash: [
    "~/Library/Preferences/local.cove.ssh.plist",
    "~/Library/Saved Application State/local.cove.ssh.savedState",
  ]
end
EOF
brew style --fix "$tap/Casks/jockey.rb" >/dev/null 2>&1 || true
echo
echo "Cask updated: local/jockey/jockey $version ($sha)"
if brew list --cask jockey >/dev/null 2>&1; then
    echo "Upgrade with:  brew reinstall --cask jockey"
else
    echo "Install with:  brew install --cask local/jockey/jockey"
fi
