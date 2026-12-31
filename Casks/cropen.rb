cask "cropen" do
  # Filled in by scripts/update-cask.sh once a release is published.
  version "0.1.1"
  sha256 "d5ce3b70ee0cfe0095ae2696133db04e2b3f6d0dbcd007976ce2bc85fa75c1de"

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
