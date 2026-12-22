cask "suye" do
  version "1.0.11,28"
  sha256 "41676ec2f54d01f01c1194e9d6f3cbad26c3c9eaea4a006af7dbbb195b106f60"

  url "https://github.com/lvminbo/Suye/releases/download/v#{version.csv.first}%2B#{version.csv.second}/SUYE-#{version.csv.first}-#{version.csv.second}-arm64-notarized.dmg"
  name "Suye"
  desc "Native macOS web browser with split views"
  homepage "https://lvminbo.github.io/Suye/"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Suye.app"
end
