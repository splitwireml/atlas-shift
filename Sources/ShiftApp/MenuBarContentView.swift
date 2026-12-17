import AppKit
import AVFoundation
import ShiftCore
import SwiftUI

struct MenuBarContentView: View {
    let model: AppModel
    @ObservedObject var updates: UpdateManager
    let openSettings: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 18) {
                ShiftDial(progress: progress, symbol: symbol)
                VStack(alignment: .leading, spacing: 4) {
                    readout
                    if model.settings.driftDetectionEnabled && model.state.isCameraWanted {
                        switch model.driftState {
                        case .collectingBaseline: caption("Learning your posture")
                        case .drifted: caption("Posture change detected")
                        default: EmptyView()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            .padding(.vertical, 16)
            actions
            ActivityView(model: model)
                .padding(.vertical, 16)
            Divider()
            footer
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .frame(width: 352)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand(perform: close)
    }

    private var header: some View {
        HStack(spacing: 8) {
            ShiftMark()
            Text("Shift").font(.system(size: 17, weight: .semibold))
            Spacer()
            Label(cameraStatus, systemImage: model.isCameraActive ? "video" : "video.slash")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .help(model.statusDetail)
            Button(action: openSettings) {
                Image(systemName: "gearshape").imageScale(.large)
            }
            .buttonStyle(ShiftButtonStyle())
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityLabel("Settings")
            .help("Settings (⌘,)")
        }
    }

    private var cameraStatus: String {
        guard model.isCameraActive else { return "Camera off" }
        if model.isSettingsPreviewOpen { return "Live preview" }
        return model.settings.captureMode == .momentary
            ? "Every \(Int(model.settings.snapshotIntervalSeconds.rounded()))s" : "Continuous"
    }

    private var progress: Double {
        switch model.state {
        case .lowVisibility(let elapsed), .nudged(let elapsed, _, _, _):
            return min(1, elapsed / Double(model.settings.thresholdMinutes * 60))
        case .settling(let count, let total):
            return min(1, Double(count) / Double(max(1, total)))
        default: return model.state.progress
        }
    }

    private var symbol: String? {
        switch model.state {
        case .paused(.cameraPermissionDenied), .paused(.cameraUnavailable): return "video.slash"
        case .paused: return "pause.fill"
        case .away: return "moon.zzz"
        case .lowVisibility: return "eye.slash"
        case .nudged(_, _, _, let until):
            return (until ?? 0) > Date().timeIntervalSince1970 ? "bell.slash" : "figure.walk"
        default: return nil
        }
    }

    @ViewBuilder private var readout: some View {
        switch model.state {
        case .still(let elapsed, let threshold, _):
            Text("Still for").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            Text(ShiftStyle.duration(elapsed))
                .font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
            let left = max(0, Int(ceil((threshold - elapsed) / 60)))
            if model.isConfirmingMovement {
                caption("Checking for a shift…")
            } else {
                caption(left > 0 ? "\(left) min until a nudge" : "Nudge due")
            }
        case .nudged(let elapsed, _, let sent, let until):
            if model.isConfirmingMovement {
                title("Checking for a shift…")
                caption("Waiting for another reading.")
            } else if let until, until > Date().timeIntervalSince1970 {
                title("Snoozed")
                caption("Until \(Date(timeIntervalSince1970: until).formatted(date: .omitted, time: .shortened))")
            } else {
                title(sent ? "Reminder sent" : "Time to shift")
                caption("Still for \(ShiftStyle.duration(elapsed))")
            }
        case .settling:
            if model.cameraPermissionStatus == .notDetermined {
                title("Set up Shift")
                caption("Allow camera access to start checking movement.")
            } else {
                title("Settling in")
                caption("Shift will nudge you after \(model.settings.thresholdMinutes) min of stillness.")
            }
        case .lowVisibility:
            title("Hard to see you")
            caption("Face the camera with both shoulders in view.")
        case .away:
            title("Away")
            caption("Checks resume when you use your Mac again.")
        case .paused(let reason):
            switch reason {
            case .manual(let until):
                title("Paused")
                if let until {
                    let day = Calendar.current.isDateInToday(until) ? "" : "tomorrow "
                    caption("Resumes \(day)at \(until.formatted(date: .omitted, time: .shortened))")
                }
            case .cameraPermissionDenied:
                title("Camera access")
                caption("Allow Shift to check movement on this Mac.")
            case .cameraUnavailable:
                title("No camera")
                caption("Connect a camera to start checking movement.")
            case .cameraBusy:
                title("Camera in use")
                caption("Checks resume when the other app is done.")
            case .quietHours:
                title("Quiet hours")
                caption("Checks resume after quiet hours.")
            case .systemAsleep, .screenLocked, .onBattery, .lowPowerMode:
                title("Paused")
                caption(reason == .onBattery ? "Running on battery" :
                        reason == .lowPowerMode ? "Low Power Mode is on" : "Your Mac is locked or asleep.")
            }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 21, weight: .semibold)).tracking(-0.4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var actions: some View {
        if model.cameraPermissionStatus != .authorized {
            Button {
                close()
                if model.cameraPermissionStatus == .notDetermined {
                    model.requestCameraPermission()
                } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label(model.cameraPermissionStatus == .notDetermined ? "Enable camera" : "Open camera privacy settings",
                      systemImage: "video").frame(maxWidth: .infinity)
            }
            .buttonStyle(ShiftButtonStyle(kind: .primary))
        } else if case .paused(.manual) = model.state {
            Button(action: model.resume) {
                Label("Resume watching", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(ShiftButtonStyle(kind: .primary))
        } else if model.isPausedState {
            Button(action: openSettings) {
                Label("Open settings", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
            }
            .buttonStyle(ShiftButtonStyle(kind: .secondary))
        } else {
            HStack(spacing: 7) {
                Button(action: model.snooze15Min) {
                    Label("Snooze 15m", systemImage: "bell.slash")
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ShiftButtonStyle(kind: .secondary))
                .disabled(!model.canSnooze)
                .help("Delay the next reminder by 15 minutes")

                Menu {
                    Button("30 minutes") { model.pause(option: .thirtyMinutes) }
                    Button("1 hour") { model.pause(option: .oneHour) }
                    Button("Until tomorrow at 8 AM") { model.pause(option: .untilTomorrow) }
                } label: {
                    Text("Pause").font(.system(size: 13, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 34)
                .background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))

                Button(action: model.markMoved) {
                    Label("I moved", systemImage: "figure.walk")
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .buttonStyle(ShiftButtonStyle())
                .keyboardShortcut("m", modifiers: .command)
                .disabled(!model.canMarkMoved)
                .help("Reset the timer if Shift missed your movement (⌘M)")
            }
        }
    }

    private var footer: some View {
        HStack {
            Button {
                close()
                updates.check()
            } label: {
                Label(updates.actionTitle, systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(updates.availableVersion == nil ? Color.secondary : ShiftStyle.accent)
            }
            .disabled(!updates.canCheck)
            .help(updates.unavailableReason ?? "Check for a signed Shift update")
            Spacer()
            Button {
                close()
                NSApp.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power").foregroundStyle(.secondary)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(ShiftButtonStyle())
        .padding(.horizontal, -5)
        .padding(.vertical, 9)
    }
}
