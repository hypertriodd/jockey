cask "jockey" do
  version "1.35"
  sha256 "acba9eec97e1c1a3ccd4cfe45016f2655646d7e9c3427131e3000bf6d78d0521"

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
