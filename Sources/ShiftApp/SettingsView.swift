import ShiftCore
import SwiftUI

struct SettingsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case general = "General"
        case camera = "Camera"
        case privacy = "Privacy"
        case updates = "Updates"

        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .general: "slider.horizontal.3"
            case .camera: "video"
            case .privacy: "hand.raised"
            case .updates: "arrow.triangle.2.circlepath"
            }
        }
    }

    @Bindable var model: AppModel
    @ObservedObject var updates: UpdateManager
    @ViewState private var showDeleteConfirmation = false
    @ViewState private var page = Page.general

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    ShiftMark()
                    Text("Shift").font(.system(size: 18, weight: .semibold))
                }
                .padding(.leading, 10)
                .padding(.bottom, 19)
                ForEach(Page.allCases) { item in
                    Button {
                        page = item
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: item.symbol).frame(width: 19)
                            Text(item.rawValue)
                            Spacer()
                            if item == .updates && updates.availableVersion != nil {
                                Circle().fill(ShiftStyle.accent).frame(width: 6, height: 6)
                            }
                        }
                    }
                    .buttonStyle(ShiftButtonStyle())
                    .background(ShiftStyle.accent.opacity(page == item ? 0.14 : 0),
                                in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
                Spacer()
                Text(ShiftStyle.version).font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 9)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 22)
            .frame(width: 168)
            .background(.thinMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(page.rawValue).font(.system(size: 20, weight: .semibold))
                    .padding(.horizontal, 21).padding(.top, 18)
                switch page {
                case .general: generalTab
                case .camera: cameraTab
                case .privacy: privacyDataTab
                case .updates: updatesTab
                }
                if let error = model.lastErrorMessage {
                    Text(error).font(.callout).foregroundStyle(.red)
                        .padding(.horizontal).padding(.bottom)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .tint(ShiftStyle.accent)
        .toggleStyle(.switch)
        .frame(width: 660, height: 540)
    }

    private var updatesTab: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable().frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Atlas - Shift").font(.headline)
                        Text(ShiftStyle.version).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(updates.actionTitle, action: updates.check)
                        .disabled(!updates.canCheck)
                }
                if let issue = updates.unavailableReason {
                    Text(issue).foregroundStyle(.secondary)
                } else {
                    LabeledContent("Last check", value: updates.lastCheck?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
                    if let failure = updates.lastFailure {
                        Text(failure).foregroundStyle(ShiftStyle.accent).font(.callout)
                    }
                    if updates.isLocal {
                        Text("Using signed releases from this Mac. Start the local feed with scripts/serve-updates.sh.")
                            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            Section("Automatic updates") {
                // Explicit closures avoid a Swift 6.2 compiler crash when converting
                // actor-isolated methods into Binding<Bool> setters.
                Toggle("Check daily", isOn: Binding(
                    get: { updates.checksAutomatically },
                    set: { updates.setChecks($0) }
                ))
                Toggle("Download and install automatically", isOn: Binding(
                    get: { updates.checksAutomatically && updates.installsAutomatically },
                    set: { updates.setInstallation($0) }
                ))
                .disabled(!updates.checksAutomatically)
                Text("Shift verifies signed updates and installs them when you quit. macOS may occasionally ask for permission.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .disabled(updates.unavailableReason != nil)
            Section {
                Label("Camera frames, posture data and activity logs stay on this Mac during update checks.",
                      systemImage: "lock").foregroundStyle(.secondary).font(.callout)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.statusHeadline)
                            .font(.headline)
                        Text(model.statusDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if case .paused(.manual) = model.state {
                        Button("Resume") {
                            model.resume()
                        }
                    } else if !model.isPausedState {
                        Button("Pause 30m") {
                            model.pause(option: .thirtyMinutes)
                        }
                    }
                    if model.canMarkMoved {
                        Button("I moved", action: model.markMoved)
                            .buttonStyle(ShiftButtonStyle())
                            .foregroundStyle(.secondary)
                            .help("Reset the timer if Shift missed your movement")
                    }
                }
            }

            Section("Stillness detection") {
                timeControl("Nudge after", unit: "min", value: Binding(
                    get: { Double(model.settings.thresholdMinutes) },
                    set: { model.settings.thresholdMinutes = Int($0.rounded()) }
                ), range: 15...90, step: 5)

                Picker("Sensitivity", selection: $model.settings.sensitivity) {
                    ForEach(SensitivityPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                if model.settings.captureMode == .momentary {
                    timeControl("Snapshot interval", unit: "s", value: $model.settings.snapshotIntervalSeconds,
                                range: 10...60, step: 5)
                } else {
                    timeControl("Check interval", unit: "s", value: $model.settings.samplingIntervalSeconds,
                                range: 2...10, step: 1)
                }
            }

            Section("Schedule") {
                Toggle("Quiet hours", isOn: $model.settings.quietHours.enabled)
                if model.settings.quietHours.enabled {
                    HStack {
                        DatePicker(
                            "From",
                            selection: quietHourBinding(forStart: true),
                            displayedComponents: .hourAndMinute
                        )
                        DatePicker(
                            "To",
                            selection: quietHourBinding(forStart: false),
                            displayedComponents: .hourAndMinute
                        )
                    }
                }

                Toggle("Pause automatically on battery", isOn: $model.settings.pauseOnBattery)
                Toggle("Launch Shift at login", isOn: $model.settings.launchAtLogin)

                if let loginMsg = model.launchAtLoginManager.lastStatusMessage {
                    Text(loginMsg)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Text("Checks pause during sleep, screen lock and Low Power Mode.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func timeControl(_ label: String, unit: String, value: Binding<Double>,
                             range: ClosedRange<Double>, step: Double) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 120, alignment: .leading)
            Slider(value: value, in: range, step: step).labelsHidden()
                .accessibilityLabel(label)
                .accessibilityValue("\(Int(value.wrappedValue.rounded())) \(unit)")
            Text("\(Int(value.wrappedValue.rounded())) \(unit)")
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
        }
    }

    // MARK: - Camera Tab

    private var cameraTab: some View {
        Form {
            Section {
                HStack {
                    Picker("Camera", selection: $model.settings.selectedCameraID) {
                        Text("Automatic").tag(Optional<String>.none)
                        ForEach(model.availableCameras) { camera in
                            Text(camera.name).tag(Optional(camera.id))
                        }
                    }
                    Button("Refresh") {
                        model.refreshCameras()
                    }
                }

                Picker("Capture mode", selection: $model.settings.captureMode) {
                    ForEach(CameraCaptureMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(model.settings.captureMode == .momentary
                     ? "Outside this preview, the camera switches off between snapshots."
                     : "Keeps the camera open continuously and discards frames between intervals.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Live preview while this page is open") {
                KeypointPreviewView(
                    previewFrame: model.latestPreviewFrame,
                    distance: model.latestDistance,
                    isCameraActive: model.isCameraActive
                )
                .onAppear {
                    model.setSettingsPreviewOpen(true)
                }
                .onDisappear {
                    model.setSettingsPreviewOpen(false)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Privacy & Data Tab

    private var privacyDataTab: some View {
        Form {
            Section("Activity on this Mac") {
                let week = model.weeklyLogsSnapshot()
                LabeledContent("Today's nudges", value: "\(model.todaySummary.nudgeCount)")
                LabeledContent("Today's total stillness", value: formatDuration(model.todaySummary.totalStillSeconds))
                if let week {
                    LabeledContent("7-day tracked stillness", value: formatDuration(week.summary.totalStillSeconds))
                    LabeledContent("Longest still period (7 days)", value: formatDuration(week.summary.longestBoutSeconds))
                }

                HStack {
                    Button("Export my week…") {
                        model.exportMyWeek()
                    }
                    Spacer()
                    Button("Delete all logs", role: .destructive) {
                        showDeleteConfirmation = true
                    }
                }
                .alert("Delete all Atlas - Shift logs?", isPresented: $showDeleteConfirmation) {
                    Button("Cancel", role: .cancel) {}
                    Button("Delete", role: .destructive) {
                        model.deleteAllLogs()
                    }
                } message: {
                    Text("This permanently deletes all local daily stillness logs from disk.")
                }
            }

            Section("Experimental") {
                Toggle("Posture drift alerts", isOn: $model.settings.driftDetectionEnabled)
                Text("Compares head scale, neck height, and pitch only against your own settled baseline.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if model.settings.driftDetectionEnabled {
                    HStack {
                        Button("This is fine") {
                            model.driftFeedbackThisIsFine()
                        }
                        Button("Wrong") {
                            model.driftFeedbackWrong()
                        }
                    }
                }

                Toggle("Record joint coordinates", isOn: $model.settings.recordTracesEnabled)
                Text("For testing only. Coordinate traces are stored separately from activity logs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func quietHourBinding(forStart: Bool) -> Binding<Date> {
        Binding<Date>(
            get: {
                let mins = forStart
                    ? model.settings.quietHours.startMinutesFromMidnight
                    : model.settings.quietHours.endMinutesFromMidnight
                let cal = Calendar.current
                let start = cal.startOfDay(for: Date())
                return cal.date(byAdding: .minute, value: mins, to: start) ?? start
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let mins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                if forStart {
                    model.settings.quietHours.startMinutesFromMidnight = mins
                } else {
                    model.settings.quietHours.endMinutesFromMidnight = mins
                }
            }
        )
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        ShiftStyle.duration(seconds)
    }
}
