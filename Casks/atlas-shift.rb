cask "atlas-shift" do
  version "0.2.1"
  sha256 "3b15ffc4c81791dc80191b7532497dc9e6eb9aae502e74341ad953a723982c0e"

  url "https://github.com/splitwireml/atlas-shift/releases/download/v#{version}/Atlas-Shift-#{version}-macos.zip"
  name "Atlas - Shift"
  desc "Menu bar movement reminders with on-device posture detection"
  homepage "https://splitwireml.github.io/atlas-shift/"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :sequoia

  app "Atlas - Shift.app"

  zap trash: [
    "~/Library/Containers/com.atlas.shift",
    "~/Library/Preferences/com.atlas.shift.plist",
  ]
end
