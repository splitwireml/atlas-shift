cask "atlas-shift" do
  version "0.2.2"
  sha256 "697fec2af5a3c6096fcc3d0059790705d5c1ab4a8c55199ad8cc2493cba33d26"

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
