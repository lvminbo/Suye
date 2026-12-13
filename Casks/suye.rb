cask "suye" do
  version "1.0.10,27"
  sha256 "ca033b8ea33ac23e97c13692433192a4938072aba0df8bf717b711c22e0e286f"

  url "https://github.com/lvminbo/Suye/releases/download/v#{version.csv.first}%2B#{version.csv.second}/SUYE-#{version.csv.first}-#{version.csv.second}-arm64-notarized.dmg"
  name "Suye"
  desc "Native macOS web browser with split views"
  homepage "https://lvminbo.github.io/Suye/"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Suye.app"
end
