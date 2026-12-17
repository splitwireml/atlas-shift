# Atlas - Shift for macOS

**Atlas - Shift** is a calm, privacy-first native Swift 6 menu-bar utility for macOS 15+ that notices prolonged stillness and nudges once, then stays quiet until you move.

## Architecture

- **`ShiftCore`** (`Sources/ShiftCore`): Pure Foundation-only engine with zero camera/UI I/O.
  - Shoulder-width normalized feature extraction (5 stillness features + 3 Tier-1 drift features)
  - Casiez et al. `OneEuroFilter` + rolling 2-minute median baseline (`RollingMedianBaseline`)
  - 6-state `StillnessDetector` (`paused`, `away`, `lowVisibility`, `settling`, `still`, `nudged`)
  - Opt-in Phase 2 `DriftDetector` comparing Tier-1 signals against the user's own settled baseline
  - `DailyLogStore` (`YYYY-MM-DD.json` timestamps and durations only) and `TraceRecording` JSONL replay
- **`ShiftPose`** (`Lab/Sources/ShiftLab/Inference`) shares subject selection, ONNX models and relative-depth measurements with Shift Lab. The Apple silicon app bundle enables it for momentary snapshots.
- **`ShiftVision`** (`Sources/ShiftVision`) manages camera and system integration.
  - `VisionPoseAnalyzer`: Single-pass `VNDetectHumanBodyPoseRequest` + `VNDetectFaceRectanglesRequest` (plus optional Tier-2 `DetectHumanBodyPose3DRequest`), instrumented with `os_signpost`
  - `CameraCaptureActor`: Low-res (`640×480` or `.low`) `AVCaptureSession` dropping intermediate frames in O(1); frames stay in memory and capture stops immediately when paused, locked, asleep, or away
  - `CameraBusyMonitor`: CoreMediaIO `kCMIODevicePropertyDeviceIsRunningSomewhere` monitor for video calls
  - `SystemStateMonitor`: Screen lock, sleep/wake, Low Power Mode, IOKit battery state, and HID idle detection
- **`ShiftSpikeCLI`** (`shift-spike`): M0 hardware benchmark, trace recording, and offline replay CLI.
- **`ShiftApp`** (`Shift`): AppKit `NSStatusItem` with a SwiftUI popover, stillness dial, daily movement summary, seven-day chart, `UNUserNotificationCenter` actions, `SMAppService` launch at login, and Settings with live keypoint preview (active only while open).

## Build & Test

```bash
swift build
swift test
```

## Snapshot memory and inference

On Apple silicon, `./scripts/bundle-app.sh` builds the menu-bar utility with the local models. The build downloads and verifies pinned artifacts in `build/lab-assets` on first use. Posture detection works offline. Optional software updates use a separate downloader. For a Vision-only build use `SHIFT_SNAPSHOTS=0 ./scripts/bundle-app.sh`. Plain SwiftPM builds and the spike CLI keep the original Vision path. Continuous capture and the settings preview also use Vision.

In momentary mode the utility turns the camera off before inference. RTMPose provides the 2D landmarks. Vision isolates the selected person before BlazePose sees the image. Uncertain associations yield incomplete samples. Only a missing model or a processing error can invoke the Vision fallback. Each check owns its model sessions and buffers and releases them before the default 15-second wait. Reopening the sessions trades CPU time for a smaller footprint between checks.

With posture drift enabled, the utility looks for three stable readings to establish a personal reference. It samples relative depth on the same masked image for calibration, then when head or torso angle or apparent scale changes. Depth attempts are at least 60 seconds apart within a tracking session. A stable reference can refresh after 10 minutes. A depth estimate of backward head movement beyond 7° interrupts a pending forward drift alert. Depth alone cannot trigger a nudge. The estimates and thresholds are experimental. Pausing, going away or changing the camera clears the snapshot reference. The snapshot analyzer retains numerical state only.

### Camera-free memory check

Run these commands on Apple silicon from the repository root. The separate profile app uses the real menu bar, snapshot worker and detectors, five scheduled 640 × 480 inputs made from the bundled NASA sample and a reset check. It runs with a separate bundle ID and no camera or notification requests. It reports the process footprint and lifetime peak in MiB. The measurement excludes live camera hardware and services. Pass `--quick` to the executable for a shorter functional check.

```sh
SHIFT_PROFILE=1 SHIFT_OUTPUT="$PWD/build/profile/Atlas - Shift.app" ./scripts/bundle-app.sh
"build/profile/Atlas - Shift.app/Contents/MacOS/Shift"
```

## Pose and depth prototype

[Shift Lab](../Lab/README.md) compares upper-body pose, relative depth and Apple 3D on the same frames. Run `./scripts/build-lab.sh --test` and open `build/Shift Lab.app`. It has a separate camera session and does not need to run for Shift to work.

## M0 Benchmark & Trace CLI

```bash
swift run shift-spike --list-cameras
swift run shift-spike --check-camera-busy
swift run shift-spike --benchmark --duration 15 --interval 3
swift run shift-spike --record /tmp/shift-trace.jsonl --duration 30
swift run shift-spike --replay /tmp/shift-trace.jsonl --threshold-min 30
```

## App Bundle & DMG Packaging

```bash
./scripts/bundle-app.sh
./scripts/package-dmg.sh
```

Built `Atlas - Shift.app` and `Atlas - Shift.dmg` outputs are placed in `build/`. For signed and notarized distribution, set `SIGN_IDENTITY="Developer ID Application: ..."` and `NOTARY_PROFILE="..."` with the HTTPS feed configuration below. Set `SHIFT_UPDATES=0` to omit Sparkle entirely.

## Menu and activity

Click Shift in the menu bar to see the current still period and the time left before a nudge. Shift resets the timer automatically when a change holds across readings. Alongside changes in posture, it measures how far the head and shoulders move together. It holds any due nudge or reminder while it confirms a change. Use **I moved** (⌘M) if Shift misses a movement, such as a stretch that starts and ends between snapshots. **Snooze 15m** delays a reminder. **Pause** stops capture until the selected time. Open Settings with the gear or ⌘,.

Today shows shifts, stillness nudges, the longest completed still period and whether the latest shift was detected or logged manually. Select **7 days** for daily shifts. A shift counts a completed period ending in detected movement or an “I moved” tap. Pausing and leaving the frame don't count. The chart uses local activity logs and never starts a camera session.

## Signed updates

Bundle builds use [Sparkle](https://sparkle-project.org/documentation/) 2.11.0. The menu and **Settings → Updates** both have **Check for Updates…**. The automatic options control daily checks and installation on quit. The app requires a signed feed bound to its bundle ID and verifies the signed archive before extraction. Sparkle's [XPC services](https://sparkle-project.org/documentation/sandboxing/) handle downloads and installation. The main app has no network client entitlement. System profile submission is off.

### On this Mac

Local builds default to daily checks and automatic installs from the loopback feed at `http://127.0.0.1:48321/appcast.xml`. Settings changes persist. The local signing key is kept in Keychain under the Sparkle account `com.atlas.shift.local`. The local server must be running when a check occurs. It only serves the release directory. Press Ctrl-C in its terminal to stop it.

```sh
./scripts/bundle-app.sh
./scripts/package-update.sh
./scripts/serve-updates.sh
```

For a subsequent release, increment `CFBundleVersion` in `Resources/Info.plist` or set `SHIFT_BUILD` when building. Use a staging path so you can test upgrading the installed copy. Update `CFBundleShortVersionString` for user-facing version changes.

```sh
export SHIFT_OUTPUT="$PWD/build/stage/Atlas - Shift.app"
SHIFT_BUILD=4 ./scripts/bundle-app.sh
./scripts/package-update.sh
```

Run `./scripts/test-updates.sh` to test tamper rejection, automatic installation, saved preferences and a manual check on a disposable app. It uses a temporary key, separate bundle identifier and loopback port 48322. It never starts capture.

### Hosted releases

The [release guide](Releasing.md) covers packaging, signatures, GitHub Pages and Homebrew. GitHub builds have an HTTPS feed and a separate signing key. Install one of those builds manually to leave the local test channel. Hosted builds leave automatic checks off until enabled in Settings.
