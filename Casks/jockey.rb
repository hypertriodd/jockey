cask "jockey" do
  version "1.34"
  sha256 "f74d539a496a55d26c370a88e59d7a34794ab2f9ad4ad515adfc24e4fbb7f3ae"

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
