<div align="center">
  <img src="website/assets/shift.svg" alt="" width="88" height="88">
  <h1>Atlas - Shift <sub>for macOS</sub></h1>
  <p><strong>A quiet reminder to move.</strong><br>Shift notices long stretches of stillness and nudges you once. Move a little and the timer resets on its own.</p>
  <p>
    <img src="https://img.shields.io/badge/macOS-15%2B-26272b?style=for-the-badge&logo=apple" alt="macOS 15 or later">
    <img src="https://img.shields.io/badge/Apple_silicon_%26_Intel-ffc37b?style=for-the-badge" alt="Universal for Apple silicon and Intel">
    <img src="https://img.shields.io/badge/Native_Swift-26272b?style=for-the-badge&logo=swift" alt="Native Swift">
  </p>
  <p>
    <a href="https://github.com/splitwireml/atlas-shift/releases/latest/download/Atlas-Shift.dmg"><strong>Download for Mac ↓</strong></a> &nbsp; · &nbsp;
    <a href="https://splitwireml.github.io/atlas-shift/">Website</a> &nbsp; · &nbsp;
    <a href="https://github.com/splitwireml/atlas-shift/releases/latest">ZIP, checksums and release notes</a>
  </p>
</div>

<p align="center">
  <img width="31%" src="website/assets/still.png" alt="Menu showing today’s activity and time to the next nudge">
  <img width="31%" src="website/assets/nudged.png" alt="Time to shift reminder">
  <img width="31%" src="website/assets/light.png" alt="Shift in light mode">
</p>

## Get started

- **Disk image** — [Download the DMG](https://github.com/splitwireml/atlas-shift/releases/latest/download/Atlas-Shift.dmg), open it and drag **Atlas - Shift** to Applications.
- **ZIP** — Unzip the macOS archive from the [latest release](https://github.com/splitwireml/atlas-shift/releases/latest) and move the app to Applications.
- **Homebrew** — Install from the [Splitwire tap](https://github.com/splitwireml/homebrew-tap).

```sh
brew install --cask splitwireml/tap/atlas-shift
open -a "Atlas - Shift"
```

If Homebrew asks you to trust the tap, review the [cask](https://github.com/splitwireml/homebrew-tap/blob/main/Casks/atlas-shift.rb) before trusting it. On versions with a trust prompt, you can limit trust to this cask with `brew trust --cask splitwireml/tap/atlas-shift`, then repeat the install.

**First launch** — This build is ad hoc signed and has not been notarized by Apple. To check a download, save its matching `.sha256` file in the same folder. For the disk image, run `shasum -a 256 -c Atlas-Shift.dmg.sha256` in that folder. If macOS blocks launch, review [Apple’s instructions](https://support.apple.com/en-us/102445) and proceed only if you trust the source.

## In the menu bar

Look for the small dial. Enable camera access to detect movement and notifications for reminders.

- Shift checks briefly every 15 seconds by default. After 30 minutes of stillness, it nudges once.
- Movement that holds across readings resets the timer. Use **I moved** for a stretch between snapshots, **Snooze** for 15 more minutes or **Pause** to stop the camera.
- See shifts, nudges and your longest completed still stretch today. Open **7 days** for your weekly pattern.
- Use **Check for Updates…** or enable daily checks and installation on quit under **Settings → Updates**. If you used the local development feed, install a GitHub build once to switch.

## Privacy and compatibility

Camera frames stay in memory and are never saved or uploaded. Activity history is stored on your Mac. In momentary mode, the camera switches off before the analysis runs. On Apple silicon, the app bundles local pose models and uses relative depth for optional posture drift checks. Intel Macs use Apple Vision. Estimates can be less reliable with poor lighting, occlusion or multiple people in view.

## Development

With Swift 6 and the macOS 15 SDK or later, run `swift test` and `./scripts/bundle-app.sh`. The local app is created at `build/Atlas - Shift.app`.

[Developer guide](docs/Development.md) · [Shift Lab](Lab/README.md) · [Release guide](docs/Releasing.md) · [Model credits](Resources/ModelNotices.txt)
