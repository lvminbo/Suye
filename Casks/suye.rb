cask "suye" do
  version "1.0.9,26"
  sha256 "1b20152b8d768c557e18947eae7dc7b9cf6cae634d67d1d9afa25066e2a47bd9"

  url "https://github.com/lvminbo/Suye/releases/download/v#{version.csv.first}%2B#{version.csv.second}/SUYE-#{version.csv.first}-#{version.csv.second}-arm64-notarized.dmg"
  name "Suye"
  desc "Native macOS web browser with split views"
  homepage "https://lvminbo.github.io/Suye/"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Suye.app"
end
