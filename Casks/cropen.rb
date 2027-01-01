cask "cropen" do
  # Filled in by scripts/update-cask.sh once a release is published.
  version "0.2.0"
  sha256 "2b1f2c066ee7ca627aec7b23a6fd08824def83f2f8793f37fe25fc81f4ee2850"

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
