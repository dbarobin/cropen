cask "cropen" do
  # Filled in by scripts/update-cask.sh once a release is published.
  version "0.1.2"
  sha256 "2ee7fc1baae825e7c70905795ff116164b21e4167525c0169e00af627c94f1f8"

  url "https://github.com/dbarobin/cropen/releases/download/v#{version}/Cropen-#{version}.dmg"
  name "Cropen"
  desc "Screenshots with annotation and automatic redaction"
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
