import Foundation

/// Reason why stillness watching is currently paused.
public enum PauseReason: Equatable, Sendable {
    case manual(until: Date?)
    case screenLocked
    case systemAsleep
    case lowPowerMode
    case onBattery
    case quietHours
    case cameraBusy
    case cameraPermissionDenied
    case cameraUnavailable

    public var displayText: String {
        switch self {
        case .manual:
            return "Paused"
        case .screenLocked:
            return "Paused (Screen locked)"
        case .systemAsleep:
            return "Paused (Asleep)"
        case .lowPowerMode:
            return "Paused (Low Power Mode)"
        case .onBattery:
            return "Paused (On battery)"
        case .quietHours:
            return "Paused (Quiet hours)"
        case .cameraBusy:
            return "Paused (Camera in use)"
        case .cameraPermissionDenied:
            return "Camera access needed"
        case .cameraUnavailable:
            return "No camera available"
        }
    }
}

/// The six-state machine from the Shift specification.
public enum StillnessState: Equatable, Sendable {
    case paused(PauseReason)
    case away
    case lowVisibility(preservedElapsed: TimeInterval)
    case settling(samplesCollected: Int, requiredSamples: Int)
    case still(elapsed: TimeInterval, threshold: TimeInterval, lastDistance: Double)
    case nudged(stillElapsed: TimeInterval, nudgedAt: TimeInterval, reminderSent: Bool, snoozedUntil: TimeInterval?)

    public var progress: Double {
        switch self {
        case .still(let elapsed, let threshold, _):
            guard threshold > 0 else { return 0 }
            return min(1.0, max(0.0, elapsed / threshold))
        case .nudged:
            return 1.0
        case .lowVisibility(let preserved):
            return preserved > 0 ? 0.5 : 0.0
        case .paused, .away, .settling:
            return 0.0
        }
    }

    public var isCameraWanted: Bool {
        switch self {
        case .paused, .away:
            return false
        case .lowVisibility, .settling, .still, .nudged:
            return true
        }
    }
}

/// Domain events emitted by `StillnessDetector`.
public enum StillnessEvent: Equatable, Sendable {
    case stateChanged(from: StillnessState, to: StillnessState)
    case sendNudge(elapsedSeconds: TimeInterval)
    case sendReminder(elapsedSeconds: TimeInterval)
    case completedBout(StillnessBout)
}

/// Tunable parameters for the stillness state machine.
public struct StillnessConfiguration: Equatable, Sendable {
    public var thresholdSeconds: TimeInterval
    public var sensitivity: SensitivityPreset
    public var baselineWindowSeconds: TimeInterval
    public var settlingDurationSeconds: TimeInterval
    public var minimumSettlingSamples: Int
    public var movementSustainSeconds: TimeInterval
    public var awayTimeoutSeconds: TimeInterval
    public var reminderDelaySeconds: TimeInterval
    public var maxSampleGapSeconds: TimeInterval
    public var baseToleranceBands: [Double]

    public init(
        thresholdSeconds: TimeInterval = 30 * 60,
        sensitivity: SensitivityPreset = .balanced,
        baselineWindowSeconds: TimeInterval = 120,
        settlingDurationSeconds: TimeInterval = 12,
        minimumSettlingSamples: Int = 3,
        movementSustainSeconds: TimeInterval = 10,
        awayTimeoutSeconds: TimeInterval = 15,
        reminderDelaySeconds: TimeInterval = 10 * 60,
        maxSampleGapSeconds: TimeInterval = 30,
        baseToleranceBands: [Double] = [0.12, 0.12, 0.08, 0.16, 0.14]
    ) {
        self.thresholdSeconds = max(60, thresholdSeconds)
        self.sensitivity = sensitivity
        self.baselineWindowSeconds = max(10, baselineWindowSeconds)
        self.settlingDurationSeconds = max(0, settlingDurationSeconds)
        self.minimumSettlingSamples = max(2, minimumSettlingSamples)
        self.movementSustainSeconds = max(1, movementSustainSeconds)
        self.awayTimeoutSeconds = max(3, awayTimeoutSeconds)
        self.reminderDelaySeconds = max(10, reminderDelaySeconds)
        self.maxSampleGapSeconds = max(5, maxSampleGapSeconds)
        self.baseToleranceBands = baseToleranceBands
    }

    public init(settings: ShiftSettings) {
        let interval = settings.activeSamplingIntervalSeconds
        let isMomentary = settings.captureMode == .momentary
        self.init(
            thresholdSeconds: TimeInterval(settings.thresholdMinutes * 60),
            sensitivity: settings.sensitivity,
            baselineWindowSeconds: max(120.0, interval * 8.0),
            settlingDurationSeconds: isMomentary ? min(15.0, interval) : 12.0,
            minimumSettlingSamples: isMomentary ? 2 : 3,
            movementSustainSeconds: isMomentary ? max(10.0, interval * 0.9) : 10.0,
            awayTimeoutSeconds: isMomentary ? max(15.0, interval * 1.5) : 15.0,
            maxSampleGapSeconds: max(30.0, interval * 2.5)
        )
    }

    public var effectiveToleranceBands: [Double] {
        let mult = sensitivity.bandMultiplier
        return baseToleranceBands.map { $0 * mult }
    }
}

/// Pure six-state stillness detector with One Euro smoothing, rolling 2-minute median baseline,
/// sustained-movement reset rule, and one-nudge + one-reminder silence guarantee.
public struct StillnessDetector: Detector, Sendable {
    public typealias Event = StillnessEvent

    public private(set) var configuration: StillnessConfiguration
    public private(set) var state: StillnessState
    public private(set) var lastDistance: Double = 0

    private var filter: VectorOneEuroFilter
    private var baseline: RollingMedianBaseline
    private var accumulatedStillSeconds: TimeInterval = 0
    private var lastValidSampleTimestamp: TimeInterval?
    private var boutStartedTimestamp: TimeInterval?
    private var movementStartedAt: TimeInterval?
    public var isConfirmingMovement: Bool { movementStartedAt != nil }
    private var noPersonStartedAt: TimeInterval?

    // Nudge tracking
    private var isNudged: Bool = false
    private var nudgedAt: TimeInterval = 0
    private var reminderSent: Bool = false
    private var snoozedUntil: TimeInterval?

    // Pause preservation
    private var pausedAt: TimeInterval?
    private var hadNudgeBeforeLowVisibility: Bool = false

    public init(configuration: StillnessConfiguration = StillnessConfiguration()) {
        self.configuration = configuration
        self.filter = VectorOneEuroFilter(dimensions: 5)
        self.baseline = RollingMedianBaseline(windowDuration: configuration.baselineWindowSeconds)
        self.state = .settling(samplesCollected: 0, requiredSamples: configuration.minimumSettlingSamples)
    }

    public mutating func updateConfiguration(_ newConfiguration: StillnessConfiguration) {
        let baselineChanged = newConfiguration.baselineWindowSeconds != configuration.baselineWindowSeconds
        if configuration != newConfiguration { movementStartedAt = nil }
        self.configuration = newConfiguration
        if baselineChanged {
            self.baseline = RollingMedianBaseline(windowDuration: newConfiguration.baselineWindowSeconds)
        }
        if case .still(let elapsed, _, let distance) = state {
            state = .still(elapsed: elapsed, threshold: newConfiguration.thresholdSeconds, lastDistance: distance)
        }
    }

    public mutating func reset() {
        resetTrackingState()
        state = .settling(samplesCollected: 0, requiredSamples: configuration.minimumSettlingSamples)
    }

    public mutating func process(_ extraction: FeatureExtractionResult, at timestamp: TimeInterval) -> [StillnessEvent] {
        if case .paused = state {
            return []
        }

        var events: [StillnessEvent] = []

        switch extraction {
        case .noPerson:
            movementStartedAt = nil
            lastValidSampleTimestamp = nil
            if noPersonStartedAt == nil {
                noPersonStartedAt = timestamp
            }
            if let started = noPersonStartedAt,
               timestamp - started >= configuration.awayTimeoutSeconds,
               state != .away {
                if let bout = buildBout(endingAt: timestamp, resolution: .away) {
                    events.append(.completedBout(bout))
                }
                resetTrackingState()
                transition(to: .away, events: &events)
            }
            return events

        case .lowVisibility:
            noPersonStartedAt = nil
            movementStartedAt = nil
            lastValidSampleTimestamp = nil
            if case .still = state {
                hadNudgeBeforeLowVisibility = false
                transition(to: .lowVisibility(preservedElapsed: accumulatedStillSeconds), events: &events)
            } else if case .nudged = state {
                hadNudgeBeforeLowVisibility = true
                transition(to: .lowVisibility(preservedElapsed: accumulatedStillSeconds), events: &events)
            } else if case .settling = state {
                hadNudgeBeforeLowVisibility = false
                transition(to: .lowVisibility(preservedElapsed: 0), events: &events)
            }
            return events

        case .valid(let frame):
            noPersonStartedAt = nil
            return processValidFrame(frame, at: timestamp, events: &events)
        }
    }

    @discardableResult
    public mutating func markMoved(at timestamp: TimeInterval) -> [StillnessEvent] {
        var events: [StillnessEvent] = []
        if let bout = buildBout(endingAt: timestamp, resolution: .markedDone) {
            events.append(.completedBout(bout))
        }
        let wasPaused = isPaused
        resetTrackingState()
        if !wasPaused {
            transition(
                to: .settling(samplesCollected: 0, requiredSamples: configuration.minimumSettlingSamples),
                events: &events
            )
        }
        return events
    }

    @discardableResult
    public mutating func snooze(for duration: TimeInterval, at timestamp: TimeInterval) -> [StillnessEvent] {
        var events: [StillnessEvent] = []
        let target = timestamp + max(1, duration)
        if case .nudged(let stillElapsed, let nudgedTimestamp, let sent, _) = state {
            snoozedUntil = target
            transition(
                to: .nudged(
                    stillElapsed: stillElapsed,
                    nudgedAt: nudgedTimestamp,
                    reminderSent: sent,
                    snoozedUntil: target
                ),
                events: &events
            )
        } else if case .still(let elapsed, _, _) = state {
            //Snoozing while still turns into a snoozed post-threshold nudge grace period
            isNudged = true
            nudgedAt = timestamp
            reminderSent = false
            snoozedUntil = target
            transition(
                to: .nudged(
                    stillElapsed: elapsed,
                    nudgedAt: timestamp,
                    reminderSent: false,
                    snoozedUntil: target
                ),
                events: &events
            )
        }
        return events
    }

    @discardableResult
    public mutating func pause(reason: PauseReason, at timestamp: TimeInterval) -> [StillnessEvent] {
        var events: [StillnessEvent] = []
        if case .paused(let currentReason) = state {
            if currentReason != reason {
                transition(to: .paused(reason), events: &events)
            }
            return events
        }
        pausedAt = timestamp
        lastValidSampleTimestamp = nil
        movementStartedAt = nil
        noPersonStartedAt = nil
        transition(to: .paused(reason), events: &events)
        return events
    }

    @discardableResult
    public mutating func resume(at timestamp: TimeInterval) -> [StillnessEvent] {
        guard case .paused = state else { return [] }
        var events: [StillnessEvent] = []
        let pauseDuration = pausedAt.map { max(0, timestamp - $0) } ?? 0
        pausedAt = nil
        lastValidSampleTimestamp = nil

        if pauseDuration > 300 {
            // Long pause: close out previous bout and re-settle baseline.
            if let bout = buildBout(endingAt: timestamp, resolution: .paused) {
                events.append(.completedBout(bout))
            }
            resetTrackingState()
            transition(
                to: .settling(samplesCollected: 0, requiredSamples: configuration.minimumSettlingSamples),
                events: &events
            )
        } else if let _ = baseline.median(), baseline.count >= configuration.minimumSettlingSamples {
            if isNudged {
                transition(
                    to: .nudged(
                        stillElapsed: accumulatedStillSeconds,
                        nudgedAt: nudgedAt,
                        reminderSent: reminderSent,
                        snoozedUntil: snoozedUntil
                    ),
                    events: &events
                )
            } else if accumulatedStillSeconds > 0 {
                transition(
                    to: .still(
                        elapsed: accumulatedStillSeconds,
                        threshold: configuration.thresholdSeconds,
                        lastDistance: lastDistance
                    ),
                    events: &events
                )
            } else {
                transition(
                    to: .settling(samplesCollected: baseline.count, requiredSamples: configuration.minimumSettlingSamples),
                    events: &events
                )
            }
        } else {
            transition(
                to: .settling(samplesCollected: baseline.count, requiredSamples: configuration.minimumSettlingSamples),
                events: &events
            )
        }
        return events
    }

    /// Used when user wakes Mac / touches HID after `.away` stops the camera.
    @discardableResult
    public mutating func wakeFromAway() -> [StillnessEvent] {
        guard case .away = state else { return [] }
        var events: [StillnessEvent] = []
        resetTrackingState()
        transition(
            to: .settling(samplesCollected: 0, requiredSamples: configuration.minimumSettlingSamples),
            events: &events
        )
        return events
    }

    private var isPaused: Bool {
        if case .paused = state { return true }
        return false
    }

    /// A lateral shift can leave head offset and tilt unchanged. Score the
    /// translation shared by the shoulders and head on its own two axes so
    /// those three unchanged features don't dilute it in the five-axis RMS.
    private func movementDistance(_ sample: [Double], from reference: [Double]) -> Double {
        let bands = configuration.effectiveToleranceBands
        let pose = scaledRMSDistance(from: sample, baseline: reference, bands: bands)
        guard bands.count >= 5 else { return pose }

        // Head position = shoulder center + relative head offset, in shoulder widths.
        func sharedDisplacement(center: Int, offset: Int) -> Double {
            let shoulders = sample[center] - reference[center]
            let head = shoulders + (sample[offset] - reference[offset])
            guard shoulders * head > 0, bands[center] > 1e-9 else { return 0 }
            return min(abs(shoulders), abs(head)) / bands[center]
        }
        let x = sharedDisplacement(center: 3, offset: 0)
        let y = sharedDisplacement(center: 4, offset: 1)
        return max(pose, sqrt((x * x + y * y) / 2))
    }

    private mutating func processValidFrame(
        _ frame: FeatureFrame,
        at timestamp: TimeInterval,
        events: inout [StillnessEvent]
    ) -> [StillnessEvent] {
        let smoothed = filter.filter(frame.stillnessVector, at: timestamp)

        // Restore from away or lowVisibility before processing
        switch state {
        case .away:
            resetTrackingState()
            transition(
                to: .settling(samplesCollected: 0, requiredSamples: configuration.minimumSettlingSamples),
                events: &events
            )
        case .lowVisibility:
            if let _ = baseline.median(), baseline.count >= configuration.minimumSettlingSamples {
                if hadNudgeBeforeLowVisibility || isNudged {
                    transition(
                        to: .nudged(
                            stillElapsed: accumulatedStillSeconds,
                            nudgedAt: nudgedAt,
                            reminderSent: reminderSent,
                            snoozedUntil: snoozedUntil
                        ),
                        events: &events
                    )
                } else {
                    transition(
                        to: .still(
                            elapsed: accumulatedStillSeconds,
                            threshold: configuration.thresholdSeconds,
                            lastDistance: lastDistance
                        ),
                        events: &events
                    )
                }
            } else {
                transition(
                    to: .settling(samplesCollected: baseline.count, requiredSamples: configuration.minimumSettlingSamples),
                    events: &events
                )
            }
        default:
            break
        }

        if case .settling = state {
            baseline.append(smoothed, at: timestamp)
            lastValidSampleTimestamp = timestamp
            if boutStartedTimestamp == nil {
                boutStartedTimestamp = timestamp
            }

            let collected = baseline.count
            let settledSpan = baseline.spanDuration + 1e-6 >= configuration.settlingDurationSeconds
            if collected >= configuration.minimumSettlingSamples && settledSpan {
                lastDistance = 0
                transition(
                    to: .still(
                        elapsed: accumulatedStillSeconds,
                        threshold: configuration.thresholdSeconds,
                        lastDistance: 0
                    ),
                    events: &events
                )
            } else {
                transition(
                    to: .settling(
                        samplesCollected: collected,
                        requiredSamples: configuration.minimumSettlingSamples
                    ),
                    events: &events
                )
            }
            return events
        }

        guard let median = baseline.median() else {
            transition(
                to: .settling(samplesCollected: 0, requiredSamples: configuration.minimumSettlingSamples),
                events: &events
            )
            return events
        }

        let distance = movementDistance(smoothed, from: median)
        lastDistance = distance

        let dt: TimeInterval
        if let prev = lastValidSampleTimestamp {
            let gap = timestamp - prev
            if gap <= 0 || gap > configuration.maxSampleGapSeconds {
                movementStartedAt = nil
            }
            dt = min(max(0, gap), configuration.maxSampleGapSeconds)
        } else {
            dt = 0
        }
        lastValidSampleTimestamp = timestamp

        if distance > 1.0 {
            if movementStartedAt == nil {
                movementStartedAt = timestamp
            }
            if let moveStart = movementStartedAt,
               timestamp - moveStart >= configuration.movementSustainSeconds {
                // Sustained movement resets stillness cleanly.
                if let bout = buildBout(endingAt: timestamp, resolution: .moved) {
                    events.append(.completedBout(bout))
                }
                resetTrackingState()
                _ = filter.filter(frame.stillnessVector, at: timestamp)
                baseline.append(frame.stillnessVector, at: timestamp)
                lastValidSampleTimestamp = timestamp
                boutStartedTimestamp = timestamp
                transition(
                    to: .settling(
                        samplesCollected: 1,
                        requiredSamples: configuration.minimumSettlingSamples
                    ),
                    events: &events
                )
                return events
            }
        } else {
            movementStartedAt = nil
            baseline.append(smoothed, at: timestamp)
        }

        accumulatedStillSeconds += dt

        if !isNudged {
            // A second reading may confirm a shift. Defer any due alert
            // until a return to baseline rules that out.
            if !isConfirmingMovement && accumulatedStillSeconds >= configuration.thresholdSeconds {
                isNudged = true
                nudgedAt = timestamp
                reminderSent = false
                snoozedUntil = nil
                transition(
                    to: .nudged(
                        stillElapsed: accumulatedStillSeconds,
                        nudgedAt: timestamp,
                        reminderSent: false,
                        snoozedUntil: nil
                    ),
                    events: &events
                )
                events.append(.sendNudge(elapsedSeconds: accumulatedStillSeconds))
            } else {
                transition(
                    to: .still(
                        elapsed: accumulatedStillSeconds,
                        threshold: configuration.thresholdSeconds,
                        lastDistance: distance
                    ),
                    events: &events
                )
            }
        } else {
            if !isConfirmingMovement && !reminderSent {
                let due: Bool
                if let snoozedUntil {
                    due = timestamp >= snoozedUntil
                } else {
                    due = (timestamp - nudgedAt) >= configuration.reminderDelaySeconds
                }
                if due {
                    reminderSent = true
                    snoozedUntil = nil
                    events.append(.sendReminder(elapsedSeconds: accumulatedStillSeconds))
                }
            }
            transition(
                to: .nudged(
                    stillElapsed: accumulatedStillSeconds,
                    nudgedAt: nudgedAt,
                    reminderSent: reminderSent,
                    snoozedUntil: snoozedUntil
                ),
                events: &events
            )
        }

        return events
    }

    private mutating func transition(to newState: StillnessState, events: inout [StillnessEvent]) {
        guard state != newState else { return }
        let oldState = state
        state = newState
        events.append(.stateChanged(from: oldState, to: newState))
    }

    private mutating func resetTrackingState() {
        filter.reset()
        baseline.reset()
        accumulatedStillSeconds = 0
        lastValidSampleTimestamp = nil
        boutStartedTimestamp = nil
        movementStartedAt = nil
        noPersonStartedAt = nil
        isNudged = false
        nudgedAt = 0
        reminderSent = false
        snoozedUntil = nil
        hadNudgeBeforeLowVisibility = false
        lastDistance = 0
    }

    private func buildBout(endingAt timestamp: TimeInterval, resolution: BoutResolution) -> StillnessBout? {
        guard accumulatedStillSeconds >= 1.0 else { return nil }
        let endDate = Date(timeIntervalSince1970: timestamp)
        let startDate = Date(timeIntervalSince1970: timestamp - accumulatedStillSeconds)
        return StillnessBout(
            startedAt: startDate,
            endedAt: endDate,
            durationSeconds: accumulatedStillSeconds,
            wasNudged: isNudged,
            resolution: resolution
        )
    }
}
