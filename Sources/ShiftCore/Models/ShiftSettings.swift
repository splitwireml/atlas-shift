import Foundation

/// How Atlas - Shift operates the camera hardware during watching.
public enum CameraCaptureMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case momentary
    case continuous

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .momentary: return "Momentary snapshot"
        case .continuous: return "Continuous"
        }
    }
}

/// Sensitivity presets scaling the stillness tolerance bands.
public enum SensitivityPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case gentle
    case balanced
    case sensitive

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gentle: return "Gentle"
        case .balanced: return "Balanced"
        case .sensitive: return "Sensitive"
        }
    }

    /// Multiplier applied to base feature tolerance bands.
    /// Larger multiplier tolerates more micro-movement before counting as shifted.
    public var bandMultiplier: Double {
        switch self {
        case .gentle: return 1.30
        case .balanced: return 1.00
        case .sensitive: return 0.75
        }
    }
}

/// Time-of-day window during which Shift automatically pauses camera watching.
public struct QuietHours: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var startMinutesFromMidnight: Int
    public var endMinutesFromMidnight: Int

    public init(
        enabled: Bool = false,
        startMinutesFromMidnight: Int = 22 * 60,
        endMinutesFromMidnight: Int = 8 * 60
    ) {
        self.enabled = enabled
        self.startMinutesFromMidnight = Self.clampMinutes(startMinutesFromMidnight)
        self.endMinutesFromMidnight = Self.clampMinutes(endMinutesFromMidnight)
    }

    public func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let current = (components.hour ?? 0) * 60 + (components.minute ?? 0)

        if startMinutesFromMidnight == endMinutesFromMidnight {
            return false
        } else if startMinutesFromMidnight < endMinutesFromMidnight {
            return current >= startMinutesFromMidnight && current < endMinutesFromMidnight
        } else {
            // Overnight span, e.g., 22:00 -> 08:00
            return current >= startMinutesFromMidnight || current < endMinutesFromMidnight
        }
    }

    private static func clampMinutes(_ value: Int) -> Int {
        max(0, min(23 * 60 + 59, value))
    }
}

/// User-configurable preferences for Shift.
public struct ShiftSettings: Codable, Equatable, Sendable {
    public var thresholdMinutes: Int
    public var sensitivity: SensitivityPreset
    public var captureMode: CameraCaptureMode
    public var samplingIntervalSeconds: Double
    public var snapshotIntervalSeconds: Double
    public var selectedCameraID: String?
    public var quietHours: QuietHours
    public var pauseOnBattery: Bool
    public var launchAtLogin: Bool
    public var driftDetectionEnabled: Bool
    public var recordTracesEnabled: Bool

    public var activeSamplingIntervalSeconds: Double {
        captureMode == .momentary ? snapshotIntervalSeconds : samplingIntervalSeconds
    }

    public init(
        thresholdMinutes: Int = 30,
        sensitivity: SensitivityPreset = .balanced,
        captureMode: CameraCaptureMode = .momentary,
        samplingIntervalSeconds: Double = 3.0,
        snapshotIntervalSeconds: Double = 15.0,
        selectedCameraID: String? = nil,
        quietHours: QuietHours = QuietHours(),
        pauseOnBattery: Bool = false,
        launchAtLogin: Bool = false,
        driftDetectionEnabled: Bool = false,
        recordTracesEnabled: Bool = false
    ) {
        self.thresholdMinutes = max(15, min(90, thresholdMinutes))
        self.sensitivity = sensitivity
        self.captureMode = captureMode
        self.samplingIntervalSeconds = max(2.0, min(10.0, samplingIntervalSeconds))
        self.snapshotIntervalSeconds = max(10.0, min(60.0, snapshotIntervalSeconds))
        self.selectedCameraID = selectedCameraID
        self.quietHours = quietHours
        self.pauseOnBattery = pauseOnBattery
        self.launchAtLogin = launchAtLogin
        self.driftDetectionEnabled = driftDetectionEnabled
        self.recordTracesEnabled = recordTracesEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case thresholdMinutes
        case sensitivity
        case captureMode
        case samplingIntervalSeconds
        case snapshotIntervalSeconds
        case selectedCameraID
        case quietHours
        case pauseOnBattery
        case launchAtLogin
        case driftDetectionEnabled
        case recordTracesEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let thresholdMinutes = try c.decodeIfPresent(Int.self, forKey: .thresholdMinutes) ?? 30
        let sensitivity = try c.decodeIfPresent(SensitivityPreset.self, forKey: .sensitivity) ?? .balanced
        let captureMode = try c.decodeIfPresent(CameraCaptureMode.self, forKey: .captureMode) ?? .momentary
        let samplingInterval = try c.decodeIfPresent(Double.self, forKey: .samplingIntervalSeconds) ?? 3.0
        let snapshotInterval = try c.decodeIfPresent(Double.self, forKey: .snapshotIntervalSeconds) ?? 15.0
        let selectedCameraID = try c.decodeIfPresent(String?.self, forKey: .selectedCameraID) ?? nil
        let quietHours = try c.decodeIfPresent(QuietHours.self, forKey: .quietHours) ?? QuietHours()
        let pauseOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? false
        let launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        let driftDetectionEnabled = try c.decodeIfPresent(Bool.self, forKey: .driftDetectionEnabled) ?? false
        let recordTracesEnabled = try c.decodeIfPresent(Bool.self, forKey: .recordTracesEnabled) ?? false

        self.init(
            thresholdMinutes: thresholdMinutes,
            sensitivity: sensitivity,
            captureMode: captureMode,
            samplingIntervalSeconds: samplingInterval,
            snapshotIntervalSeconds: snapshotInterval,
            selectedCameraID: selectedCameraID,
            quietHours: quietHours,
            pauseOnBattery: pauseOnBattery,
            launchAtLogin: launchAtLogin,
            driftDetectionEnabled: driftDetectionEnabled,
            recordTracesEnabled: recordTracesEnabled
        )
    }

    public static let `default` = ShiftSettings()
}
