cask "jockey" do
  version "1.36"
  sha256 "e6479153129699cd58ea8ba44d8d0733bb0d1fa9554b577146e3c863a9a43b64"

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
