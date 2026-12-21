cask "jockey" do
  version "1.25"
  sha256 "b89affcca0dc52271a201bf5cf4b5e5266edfea14b3c8943119b2dfa3240e6e0"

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
