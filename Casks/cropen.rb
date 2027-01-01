cask "cropen" do
  # Filled in by scripts/update-cask.sh once a release is published.
  version "0.1.3"
  sha256 "015169b02dc8a8aa041aec67defbeab918f923c930e20a0fc1cd7038b3317e36"

  url "https://github.com/dbarobin/cropen/releases/download/v#{version}/Cropen-#{version}.dmg"
  name "Cropen"
  desc "Screenshots with automatic redaction, and screen recording"
  homepage "https://github.com/dbarobin/cropen"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Cropen.app"

  uninstall quit: "io.github.dbarobin.cropen"

  zap trash: [
    "~/Library/Application Support/Cropen",
    "~/Library/Caches/io.github.dbarobin.cropen",
    "~/Library/LaunchAgents/io.github.dbarobin.cropen.login.plist",
    "~/Library/Preferences/io.github.dbarobin.cropen.plist",
  ]

  caveats <<~EOS
    Cropen is not notarized by Apple. If macOS blocks the first launch, open
    System Settings > Privacy & Security and choose "Open Anyway".
  EOS
end
