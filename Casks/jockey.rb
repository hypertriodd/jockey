cask "jockey" do
  version "1.21"
  sha256 "11a01a348e7ac4274314a084f6f6c9012df876d79c4dfe08fbb425fefa1189fc"

  # Private repository: release assets are fetched through the API with a token.
  # Set HOMEBREW_GITHUB_API_TOKEN, for example: export HOMEBREW_GITHUB_API_TOKEN=$(gh auth token)
  url "https://api.github.com/repos/hypertriodd/jockey/releases/assets/916813144",
      header: [
        "Accept: application/octet-stream",
        "Authorization: Bearer #{ENV.fetch("HOMEBREW_GITHUB_API_TOKEN", "")}",
      ]
  name "Jockey"
  desc "SSH, SFTP and serial console manager"
  homepage "https://github.com/hypertriodd/jockey"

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
