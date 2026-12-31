cask "cropen" do
  # Filled in by scripts/update-cask.sh once a release is published.
  version "0.1.0"
  sha256 "503c6ba54d4e7dd90e2110607dfa3cb2247454e4f435cef32f157ccd9b8dd722"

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
    "~/Library/Preferences/io.github.dbarobin.cropen.plist",
  ]

  caveats <<~EOS
    Cropen is not notarized by Apple. If macOS blocks the first launch, open
    System Settings > Privacy & Security and choose "Open Anyway".
  EOS
end
