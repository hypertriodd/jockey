cask "jockey" do
  version "1.23"
  sha256 "bc7fe631ad3d54067e69876b7256c8efd6011a31b41a9d929a0dfeb4a8ee767e"

  url "https://github.com/hypertriodd/jockey/releases/download/v#{version}/Jockey-#{version}.dmg"
  name "Jockey"
  desc "SSH, SFTP and serial console manager"
  homepage "https://github.com/hypertriodd/jockey"

  depends_on macos: :ventura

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
