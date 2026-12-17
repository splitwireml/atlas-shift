import AppKit
import AVFoundation
import Foundation
import Observation
import ShiftCore
import ShiftVision
import UniformTypeIdentifiers

public enum PauseDurationOption: Sendable {
    case thirtyMinutes
    case oneHour
    case untilTomorrow
}

/// Central `@MainActor` model coordinating capture, Vision pose extraction,
/// stillness/drift detectors, auto-pause policies, notifications, and daily logs.
@MainActor
@Observable
public final class AppModel {
    private static let settingsDefaultsKey = "shift.settings.v1"

    public var settings: ShiftSettings {
        didSet {
            guard settings != oldValue else { return }
            saveSettings()
            applySettingsChange(from: oldValue, to: settings)
        }
    }

    public private(set) var state: StillnessState
    public private(set) var driftState: DriftState
    public private(set) var isCameraActive: Bool = false
    public private(set) var todaySummary: DailyLog
    public private(set) var availableCameras: [CameraInfo] = []
    public private(set) var latestPreviewFrame: PreviewFrame?
    public private(set) var latestFeatureFrame: FeatureFrame?
    public private(set) var latestDistance: Double = 0
    public private(set) var cameraPermissionStatus: AVAuthorizationStatus
    public private(set) var systemConditions: SystemConditions
    public private(set) var lastErrorMessage: String?

    private var stillnessDetector: StillnessDetector
    private var driftDetector: DriftDetector
    private let extractor = FeatureExtractor()
    private let logStore: DailyLogStore
    private let captureActor = CameraCaptureActor()
    private let systemMonitor = SystemStateMonitor()
    public let notificationManager = NotificationManager()
    public let launchAtLoginManager = LaunchAtLoginManager()

    private var manualPauseUntil: Date?
    private var isManuallyPaused: Bool = false
    private var isOtherAppUsingCamera: Bool = false
    private(set) var isSettingsPreviewOpen: Bool = false
    private var nextDay: Date = .distantFuture
    private var isStarted: Bool = false
    private var reconcileTask: Task<Void, Never>?
    private var traceWriter: TraceWriter?

    public init(logStore: DailyLogStore = DailyLogStore()) {
        let loadedSettings = Self.loadSettings()
        self.settings = loadedSettings
        self.logStore = logStore
        self.stillnessDetector = StillnessDetector(configuration: StillnessConfiguration(settings: loadedSettings))
        self.driftDetector = DriftDetector(configuration: DriftConfiguration(enabled: loadedSettings.driftDetectionEnabled))
        self.state = .settling(samplesCollected: 0, requiredSamples: 3)
        self.driftState = loadedSettings.driftDetectionEnabled ? .collectingBaseline(elapsed: 0) : .inactive
        self.todaySummary = (try? logStore.todaySummary()) ?? DailyLog(dateString: DailyLogStore.dateString(for: Date()))
        self.cameraPermissionStatus = CameraCaptureActor.authorizationStatus()
        self.systemConditions = systemMonitor.conditions
        nextDay = Calendar.current.dateInterval(of: .day, for: Date())?.end ?? .distantFuture
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        refreshCameras()
        notificationManager.onAction = { [weak self] action in
            self?.handleNotificationAction(action)
        }
        notificationManager.configure()

        systemMonitor.start { [weak self] conditions in
            self?.systemConditions = conditions
            self?.reconcileStateAndCapture()
        }

        Task { [weak self] in
            guard let self else { return }
            await self.captureActor.setHandlers(
                onSample: { [weak self] sample in
                    Task { @MainActor in
                        self?.handleIncomingPoseSample(sample)
                    }
                },
                onPreview: { [weak self] frame in
                    Task { @MainActor in
                        guard let self, self.isSettingsPreviewOpen else { return }
                        self.latestPreviewFrame = frame
                    }
                },
                onEvent: { [weak self] event in
                    Task { @MainActor in
                        self?.handleCaptureEvent(event)
                    }
                }
            )
            await self.ensureCameraPermissionAndStart()
        }

        startReconcileTimer()
    }

    public func shutdown() async {
        reconcileTask?.cancel()
        reconcileTask = nil
        systemMonitor.stop()
        await captureActor.stop()
        isCameraActive = false
    }

    var isConfirmingMovement: Bool { stillnessDetector.isConfirmingMovement }

    public var statusHeadline: String {
        if isConfirmingMovement { return "Checking for a shift…" }
        switch state {
        case .paused(let reason):
            if case .manual(let until) = reason, let until {
                return "Paused until \(Self.shortTimeFormatter.string(from: until))"
            }
            return reason.displayText
        case .away:
            return "Away · Camera paused"
        case .lowVisibility:
            return "Can't see you clearly"
        case .settling:
            return "Settling in…"
        case .still(let elapsed, _, _):
            let mins = Int(elapsed / 60)
            if mins < 1 {
                return "Watching · Just started"
            }
            return "Still for \(mins) min"
        case .nudged(let elapsed, _, _, let snoozedUntil):
            let mins = Int(elapsed / 60)
            if let snoozedUntil, snoozedUntil > Date().timeIntervalSince1970 {
                let remaining = max(1, Int(ceil((snoozedUntil - Date().timeIntervalSince1970) / 60)))
                return "Snoozed (\(remaining) min left)"
            }
            return "Still for \(mins) min · Time to shift"
        }
    }

    public var statusDetail: String {
        let cameraLabel: String
        if isCameraActive && isSettingsPreviewOpen {
            cameraLabel = "Live preview"
        } else if isCameraActive {
            switch settings.captureMode {
            case .momentary:
                cameraLabel = "Snapshot every \(Int(settings.snapshotIntervalSeconds.rounded())) s"
            case .continuous:
                cameraLabel = "Camera active"
            }
        } else {
            cameraLabel = "Camera off"
        }
        if settings.driftDetectionEnabled {
            switch driftState {
            case .drifted:
                return "\(cameraLabel) · Drift noticed"
            case .collectingBaseline:
                return "\(cameraLabel) · Learning baseline"
            default:
                break
            }
        }
        return cameraLabel
    }

    public var canMarkMoved: Bool {
        switch state {
        case .still, .nudged, .lowVisibility:
            return true
        case .paused, .away, .settling:
            return false
        }
    }

    public var canSnooze: Bool {
        switch state {
        case .still, .nudged:
            return true
        default:
            return false
        }
    }

    public var isPausedState: Bool {
        if case .paused = state { return true }
        return false
    }

    // MARK: - User Actions

    public func markMoved() {
        let events = stillnessDetector.markMoved(at: Date().timeIntervalSince1970)
        processStillnessEvents(events)
        latestDistance = 0
    }

    public func snooze15Min() {
        snooze(minutes: 15)
    }

    public func snooze(minutes: Int) {
        let events = stillnessDetector.snooze(
            for: TimeInterval(minutes * 60),
            at: Date().timeIntervalSince1970
        )
        processStillnessEvents(events)
        try? logStore.recordSnooze()
        refreshTodaySummary()
    }

    public func pause(option: PauseDurationOption) {
        let now = Date()
        let until: Date
        switch option {
        case .thirtyMinutes:
            until = now.addingTimeInterval(30 * 60)
        case .oneHour:
            until = now.addingTimeInterval(60 * 60)
        case .untilTomorrow:
            let cal = Calendar.current
            let startOfToday = cal.startOfDay(for: now)
            until = cal.date(byAdding: .day, value: 1, to: startOfToday)?.addingTimeInterval(8 * 3600)
                ?? now.addingTimeInterval(12 * 3600)
        }
        isManuallyPaused = true
        manualPauseUntil = until
        reconcileStateAndCapture()
    }

    public func resume() {
        isManuallyPaused = false
        manualPauseUntil = nil
        isOtherAppUsingCamera = CameraBusyMonitor.isOtherAppUsingCamera(
            shiftSessionActive: false,
            activeCameraUID: nil
        )
        reconcileStateAndCapture()
    }

    public func refreshCameras() {
        availableCameras = CameraDiscovery.availableCameras()
    }

    public func requestCameraPermission() {
        Task {
            let granted = await CameraCaptureActor.requestAccess()
            self.cameraPermissionStatus = CameraCaptureActor.authorizationStatus()
            if granted {
                self.lastErrorMessage = nil
                self.reconcileStateAndCapture()
            } else {
                self.reconcileStateAndCapture()
            }
        }
    }

    public func setSettingsPreviewOpen(_ open: Bool) {
        guard isSettingsPreviewOpen != open else { return }
        isSettingsPreviewOpen = open
        if !open {
            latestPreviewFrame = nil
        }
        Task {
            await captureActor.setPreviewEnabled(open)
        }
    }

    public func driftFeedbackThisIsFine() {
        driftDetector.recordThisIsFine()
        driftState = driftDetector.state
    }

    public func driftFeedbackWrong() {
        driftDetector.recordWrong()
        driftState = driftDetector.state
    }

    public func exportMyWeek() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "shift-week-\(DailyLogStore.dateString(for: Date())).json"
        panel.title = "Export Atlas - Shift Week"

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try logStore.exportWeek()
            try data.write(to: url, options: [.atomic])
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    public func deleteAllLogs() {
        do {
            try logStore.deleteAllLogs()
            refreshTodaySummary()
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "Failed to delete logs: \(error.localizedDescription)"
        }
    }

    public func weeklyLogsSnapshot() -> WeeklyAtlasExport? {
        try? logStore.week()
    }

    func refreshStatus() {
        refreshTodaySummary()
        let permission = CameraCaptureActor.authorizationStatus()
        if permission != cameraPermissionStatus {
            cameraPermissionStatus = permission
            if isStarted { reconcileStateAndCapture() }
        }
    }

    // MARK: - Internal Pipeline

    private func ensureCameraPermissionAndStart() async {
        let status = CameraCaptureActor.authorizationStatus()
        cameraPermissionStatus = status
        if status == .notDetermined {
            _ = await CameraCaptureActor.requestAccess()
            cameraPermissionStatus = CameraCaptureActor.authorizationStatus()
        }
        reconcileStateAndCapture()
    }

    #if SHIFT_PROFILE
    /// The separate profile bundle never starts capture or registers for
    /// notifications. It uses the menu, real snapshot worker and detectors.
    func profileSnapshots() async throws {
        func report(_ label: String) {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info)/MemoryLayout<integer_t>.size)
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            precondition(status == KERN_SUCCESS)
            let line = String(format: "%@  footprint %.1f MiB  peak %.1f MiB\n", label,
                              Double(info.phys_footprint)/1048576, Double(info.ledger_phys_footprint_peak)/1048576)
            FileHandle.standardOutput.write(Data(line.utf8))
        }
        guard let url = Bundle.main.url(forResource: "astronaut", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadUnknown) }
        report("Before inference")
        driftDetector.setEnabled(true)
        let wait = CommandLine.arguments.contains("--quick") ? 1 : 15
        var depthChecks = 0
        for i in 1...5 {
            let (sample, checks) = try await captureActor.checkSnapshot(image, timestamp: Double(i)*15, drift: true)
            guard case .valid(let features) = extractor.extract(from: sample), sample.pose3D != nil,
                  checks == (i < 3 ? 0 : 1) else { throw CocoaError(.coderInvalidValue) }
            latestFeatureFrame = features
            _ = stillnessDetector.process(.valid(features), at: sample.timestamp)
            _ = driftDetector.process(.valid(features), at: sample.timestamp,
                                      depthHeadChange: sample.pose3D?.depthHeadChangeRadians)
            report("Check \(i)  \(checks == depthChecks ? "pose" : "pose + depth")  \(Int(sample.poseLatencyMs ?? 0)) ms")
            depthChecks = checks
            try await Task.sleep(for: .seconds(wait))
            report("After \(wait)s")
        }
        await captureActor.stop()
        let (_, checks) = try await captureActor.checkSnapshot(image, timestamp: 105, drift: true)
        guard checks == depthChecks else { throw CocoaError(.coderInvalidValue) }
        report("After reset")
    }
    #endif

    private func handleIncomingPoseSample(_ sample: BodyPoseSample) {
        if settings.recordTracesEnabled {
            appendTraceSample(sample)
        }

        let extraction = extractor.extract(from: sample)
        if case .valid(let frame) = extraction {
            latestFeatureFrame = frame
        }

        let events = stillnessDetector.process(extraction, at: sample.timestamp)
        processStillnessEvents(events)
        latestDistance = stillnessDetector.lastDistance

        if settings.driftDetectionEnabled {
            let driftEvents = driftDetector.process(extraction, at: sample.timestamp,
                                                   depthHeadChange: sample.pose3D?.depthHeadChangeRadians)
            processDriftEvents(driftEvents)
        }

        if case .away = stillnessDetector.state {
            reconcileStateAndCapture()
        }
    }

    private func processStillnessEvents(_ events: [StillnessEvent]) {
        for event in events {
            switch event {
            case .stateChanged(_, let newState):
                self.state = newState
            case .sendNudge(let elapsed):
                notificationManager.sendStillnessNudge(elapsedSeconds: elapsed)
                try? logStore.recordNudge()
                refreshTodaySummary()
            case .sendReminder:
                notificationManager.sendStillnessReminder()
            case .completedBout(let bout):
                if bout.wasNudged { notificationManager.clearStillnessAlerts() }
                try? logStore.recordBout(bout)
                refreshTodaySummary()
            }
        }
        self.state = stillnessDetector.state
    }

    private func processDriftEvents(_ events: [DriftEvent]) {
        for event in events {
            switch event {
            case .stateChanged(_, let newState):
                self.driftState = newState
            case .sendDriftNudge:
                notificationManager.sendDriftNudge()
            }
        }
        self.driftState = driftDetector.state
    }

    private func handleCaptureEvent(_ event: CaptureRuntimeEvent) {
        switch event {
        case .started:
            isCameraActive = true
            lastErrorMessage = nil
        case .stopped:
            isCameraActive = false
            latestPreviewFrame = nil
        case .interruptedByOtherApp:
            isCameraActive = false
            latestPreviewFrame = nil
            isOtherAppUsingCamera = true
            reconcileStateAndCapture()
        case .failed(let message):
            isCameraActive = false
            lastErrorMessage = message
        }
    }

    private func handleNotificationAction(_ action: NotificationActionResult) {
        switch action {
        case .stillnessDone:
            if case .nudged = state { markMoved() }
        case .stillnessSnooze10Min:
            if case .nudged = state { snooze(minutes: 10) }
        case .driftThisIsFine:
            driftFeedbackThisIsFine()
        case .driftWrong:
            driftFeedbackWrong()
        }
    }

    private func activePauseReason(at now: Date) -> PauseReason? {
        if systemConditions.isSystemAsleep {
            return .systemAsleep
        }
        if systemConditions.isScreenLocked {
            return .screenLocked
        }
        if systemConditions.isLowPowerMode {
            return .lowPowerMode
        }
        if settings.pauseOnBattery && systemConditions.isOnBattery {
            return .onBattery
        }
        if settings.quietHours.isActive(at: now) {
            return .quietHours
        }
        if isManuallyPaused {
            if let until = manualPauseUntil, now >= until {
                isManuallyPaused = false
                manualPauseUntil = nil
            } else {
                return .manual(until: manualPauseUntil)
            }
        }
        if cameraPermissionStatus == .denied || cameraPermissionStatus == .restricted {
            return .cameraPermissionDenied
        }
        if isOtherAppUsingCamera {
            return .cameraBusy
        }
        if availableCameras.isEmpty && CameraDiscovery.availableCameras().isEmpty {
            return .cameraUnavailable
        }
        return nil
    }

    private func reconcileStateAndCapture() {
        let now = Date()
        let timestamp = now.timeIntervalSince1970

        if let reason = activePauseReason(at: now) {
            let events = stillnessDetector.pause(reason: reason, at: timestamp)
            processStillnessEvents(events)
            Task {
                await captureActor.stop()
            }
            return
        }

        if case .paused = stillnessDetector.state {
            let events = stillnessDetector.resume(at: timestamp)
            processStillnessEvents(events)
        }

        if case .away = stillnessDetector.state {
            Task {
                await captureActor.stop()
            }
            return
        }

        guard cameraPermissionStatus == .authorized else {
            return
        }

        let cameraID = settings.selectedCameraID
        let interval = settings.activeSamplingIntervalSeconds
        let mode = settings.captureMode
        let previewOpen = isSettingsPreviewOpen
        let checkDrift = settings.driftDetectionEnabled

        Task {
            await captureActor.start(
                cameraID: cameraID,
                intervalSeconds: interval,
                mode: mode,
                previewEnabled: previewOpen,
                include3D: false,
                checkDrift: checkDrift
            )
        }
    }

    private func startReconcileTimer() {
        reconcileTask?.cancel()
        reconcileTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled else { break }

                if Date() >= self.nextDay { self.refreshTodaySummary() }
                let activeUID = await self.captureActor.activeCameraUID
                let hardwareRunning = await self.captureActor.isHardwareSessionRunning
                let externalBusy = CameraBusyMonitor.isOtherAppUsingCamera(
                    shiftSessionActive: hardwareRunning,
                    activeCameraUID: activeUID
                )

                if self.isOtherAppUsingCamera != externalBusy {
                    self.isOtherAppUsingCamera = externalBusy
                    self.reconcileStateAndCapture()
                    continue
                }

                // If away, check HID activity so Shift resumes watching when the user returns.
                if case .away = self.stillnessDetector.state {
                    let idle = SystemStateMonitor.secondsSinceLastUserInput()
                    if idle < 5.0 {
                        let events = self.stillnessDetector.wakeFromAway()
                        self.processStillnessEvents(events)
                        self.reconcileStateAndCapture()
                        continue
                    }
                }

                self.reconcileStateAndCapture()
            }
        }
    }

    private func applySettingsChange(from old: ShiftSettings, to updated: ShiftSettings) {
        let config = StillnessConfiguration(settings: updated)
        stillnessDetector.updateConfiguration(config)
        state = stillnessDetector.state

        if old.activeSamplingIntervalSeconds != updated.activeSamplingIntervalSeconds {
            Task {
                await captureActor.updateInterval(updated.activeSamplingIntervalSeconds)
            }
        }
        if old.selectedCameraID != updated.selectedCameraID || old.captureMode != updated.captureMode {
            Task {
                await captureActor.stop()
                self.reconcileStateAndCapture()
            }
        }
        if old.driftDetectionEnabled != updated.driftDetectionEnabled {
            driftDetector.setEnabled(updated.driftDetectionEnabled)
            driftState = driftDetector.state
        }
        if old.launchAtLogin != updated.launchAtLogin {
            _ = launchAtLoginManager.setEnabled(updated.launchAtLogin)
        }
        if !updated.recordTracesEnabled {
            traceWriter = nil
        }
        reconcileStateAndCapture()
    }

    private func appendTraceSample(_ sample: BodyPoseSample) {
        if traceWriter == nil {
            let dir = DailyLogStore.defaultDirectoryURL()
                .deletingLastPathComponent()
                .appendingPathComponent("traces", isDirectory: true)
            let fileURL = dir.appendingPathComponent("\(DailyLogStore.dateString(for: Date())).jsonl")
            traceWriter = try? TraceWriter(fileURL: fileURL)
        }
        try? traceWriter?.append(RecordedSample(timestamp: sample.timestamp, pose: sample))
    }

    private func refreshTodaySummary() {
        nextDay = Calendar.current.dateInterval(of: .day, for: Date())?.end ?? .distantFuture
        todaySummary = (try? logStore.todaySummary()) ?? DailyLog(dateString: DailyLogStore.dateString(for: Date()))
    }

    private static func loadSettings() -> ShiftSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsDefaultsKey),
              let decoded = try? JSONDecoder().decode(ShiftSettings.self, from: data) else {
            return .default
        }
        return decoded
    }

    private func saveSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Self.settingsDefaultsKey)
    }

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()
}
