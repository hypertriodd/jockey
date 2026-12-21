#!/bin/bash
# Publishes the current version as a GitHub release and updates the Homebrew cask
# in this repository (Casks/jockey.rb), which doubles as a Homebrew tap.
#   bash Release.command
# Needs: gh logged in with push access, a clean working tree, and the version in
# Info.plist (CFBundleShortVersionString) raised for each new release.
#
# Installing on a Mac (the repository is private, so brew needs a token that can read it):
#   HOMEBREW_GITHUB_API_TOKEN: fine-grained token, this repository only, Contents read-only,
#   kept in Keychain and loaded from ~/.zshrc (see README, "Read-only download token")
#   brew tap hypertriodd/jockey https://github.com/hypertriodd/jockey
#   brew trust hypertriodd/jockey
#   brew install --cask hypertriodd/jockey/jockey
set -euo pipefail
cd "$(dirname "$0")"
repo="hypertriodd/jockey"
command -v gh >/dev/null || { echo "Install the GitHub CLI: brew install gh"; exit 1; }
if [[ -n "$(git status --porcelain)" ]]; then
    echo "Commit or stash your changes first, so the release matches a commit."; exit 1
fi

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
tag="v$version"
if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
    echo "Release $tag already exists. Raise CFBundleShortVersionString (and CFBundleVersion) in Info.plist first."
    exit 1
fi

git push -q origin HEAD
bash ./Package.command
dmg="dist/Jockey-$version.dmg"
sha=$(shasum -a 256 "$dmg" | cut -d' ' -f1)

gh release create "$tag" "$dmg" "dist/Jockey-$version.pkg" --repo "$repo" --target "$(git rev-parse HEAD)" \
    --title "Jockey $version" --notes "Install with Homebrew: brew install --cask hypertriodd/jockey/jockey (see README), or download the .dmg / .pkg below."
asset=$(gh api "repos/$repo/releases/tags/$tag" --jq ".assets[] | select(.name == \"Jockey-$version.dmg\") | .id")

mkdir -p Casks
cat > Casks/jockey.rb <<EOF
cask "jockey" do
  version "$version"
  sha256 "$sha"

  # Private repository: release assets are fetched through the API with a token.
  # Set HOMEBREW_GITHUB_API_TOKEN to a read-only fine-grained token (see the README).
  url "https://api.github.com/repos/$repo/releases/assets/$asset",
      header: [
        "Accept: application/octet-stream",
        "Authorization: Bearer #{ENV.fetch("HOMEBREW_GITHUB_API_TOKEN", "")}",
      ]
  name "Jockey"
  desc "SSH, SFTP and serial console manager"
  homepage "https://github.com/$repo"

  depends_on macos: ">= :ventura"

  app "Jockey.app"

  # Signed locally, not notarized: drop the download quarantine so Gatekeeper opens it.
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
git add Casks/jockey.rb
git commit -q -m "Cask: Jockey $version"
git push -q origin HEAD
echo
echo "Released $tag and updated Casks/jockey.rb (sha256 $sha)."
echo "Upgrade on a Mac with:  brew update && brew upgrade --cask jockey"
