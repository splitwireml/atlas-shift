import Foundation

/// Phase 2 opt-in posture drift states comparing Tier 1 features against the user's own baseline.
public enum DriftState: Equatable, Sendable {
    case inactive
    case collectingBaseline(elapsed: TimeInterval)
    case monitoring(score: Double)
    case drifted(score: Double, alerted: Bool)
}

/// Events emitted by `DriftDetector`.
public enum DriftEvent: Equatable, Sendable {
    case stateChanged(from: DriftState, to: DriftState)
    case sendDriftNudge(score: Double)
}

public struct DriftConfiguration: Equatable, Sendable {
    public var enabled: Bool
    public var baselineDurationSeconds: TimeInterval
    public var minimumBaselineSamples: Int
    public var driftSustainSeconds: TimeInterval
    public var recoverySustainSeconds: TimeInterval
    public var toleranceBands: [Double] // [headToShoulderScale, neckHeight, facePitch]
    public var baselineAdaptationRate: Double

    public init(
        enabled: Bool = false,
        baselineDurationSeconds: TimeInterval = 600,
        minimumBaselineSamples: Int = 10,
        driftSustainSeconds: TimeInterval = 300,
        recoverySustainSeconds: TimeInterval = 15,
        toleranceBands: [Double] = [0.10, 0.12, 0.18],
        baselineAdaptationRate: Double = 0.002
    ) {
        self.enabled = enabled
        self.baselineDurationSeconds = max(10, baselineDurationSeconds)
        self.minimumBaselineSamples = max(3, minimumBaselineSamples)
        self.driftSustainSeconds = max(5, driftSustainSeconds)
        self.recoverySustainSeconds = max(3, recoverySustainSeconds)
        self.toleranceBands = toleranceBands
        self.baselineAdaptationRate = max(0, min(0.2, baselineAdaptationRate))
    }
}

/// Opt-in Phase 2 drift detector using Tier 1 signals (`headToShoulderScale`, `neckHeight`, `facePitch`)
/// compared strictly against the user's own settled baseline.
public struct DriftDetector: Detector, Sendable {
    public typealias Event = DriftEvent

    public private(set) var configuration: DriftConfiguration
    public private(set) var state: DriftState
    public private(set) var currentBaseline: [Double]?
    public private(set) var lastSmoothedVector: [Double]?
    public private(set) var fineFeedbackCount: Int = 0
    public private(set) var wrongFeedbackCount: Int = 0

    private var filter = VectorOneEuroFilter(dimensions: 3, minCutoff: 0.08, beta: 0.4, dCutoff: 0.5)
    private var baselineCollector: RollingMedianBaseline
    private var baselineStartTime: TimeInterval?
    private var driftStartedAt: TimeInterval?
    private var recoveryStartedAt: TimeInterval?
    private var alertedForCurrentDrift: Bool = false

    public init(configuration: DriftConfiguration = DriftConfiguration()) {
        self.configuration = configuration
        self.baselineCollector = RollingMedianBaseline(windowDuration: configuration.baselineDurationSeconds)
        self.state = configuration.enabled ? .collectingBaseline(elapsed: 0) : .inactive
    }

    public mutating func setEnabled(_ enabled: Bool) {
        guard configuration.enabled != enabled else { return }
        configuration.enabled = enabled
        reset()
    }

    public mutating func reset() {
        filter.reset()
        baselineCollector.reset()
        currentBaseline = nil
        lastSmoothedVector = nil
        baselineStartTime = nil
        driftStartedAt = nil
        recoveryStartedAt = nil
        alertedForCurrentDrift = false
        state = configuration.enabled ? .collectingBaseline(elapsed: 0) : .inactive
    }

    public mutating func process(_ extraction: FeatureExtractionResult, at timestamp: TimeInterval) -> [DriftEvent] {
        process(extraction, at: timestamp, depthHeadChange: nil)
    }

    /// An independent depth observation can interrupt a suspected forward
    /// drift. It cannot trigger a nudge or replace the user's Tier 1 baseline.
    public mutating func process(_ extraction: FeatureExtractionResult, at timestamp: TimeInterval,
                                 depthHeadChange: Double?) -> [DriftEvent] {
        guard configuration.enabled else { return [] }
        guard case .valid(let frame) = extraction else {
            return []
        }

        guard let scale = frame.headToShoulderScale else {
            return []
        }
        let pitch = frame.facePitch ?? 0.0
        let raw = [scale, frame.neckHeight, pitch]
        let smoothed = filter.filter(raw, at: timestamp)
        lastSmoothedVector = smoothed

        var events: [DriftEvent] = []

        if currentBaseline == nil {
            if baselineStartTime == nil {
                baselineStartTime = timestamp
            }
            baselineCollector.append(smoothed, at: timestamp)
            let elapsed = max(0, timestamp - (baselineStartTime ?? timestamp))

            if baselineCollector.count >= configuration.minimumBaselineSamples,
               elapsed + 1e-6 >= configuration.baselineDurationSeconds,
               let median = baselineCollector.median() {
                currentBaseline = median
                transition(to: .monitoring(score: 0), events: &events)
            } else {
                transition(to: .collectingBaseline(elapsed: elapsed), events: &events)
            }
            return events
        }

        guard var baseline = currentBaseline else { return [] }
        let score = computeDirectionalDriftScore(sample: smoothed, baseline: baseline)

        if score > 1.0 {
            recoveryStartedAt = nil
            if let depthHeadChange, depthHeadChange < -7 * .pi / 180 {
                driftStartedAt = nil
                transition(to: .monitoring(score: score), events: &events)
                return events
            }
            if driftStartedAt == nil {
                driftStartedAt = timestamp
            }
            let driftDuration = timestamp - (driftStartedAt ?? timestamp)
            if driftDuration >= configuration.driftSustainSeconds {
                let shouldAlert = !alertedForCurrentDrift
                alertedForCurrentDrift = true
                transition(to: .drifted(score: score, alerted: true), events: &events)
                if shouldAlert {
                    events.append(.sendDriftNudge(score: score))
                }
            } else {
                transition(to: .monitoring(score: score), events: &events)
            }
        } else {
            if score < 0.7 {
                // Slowly adapt baseline during comfortable neutral periods
                let alpha = configuration.baselineAdaptationRate
                if alpha > 0 {
                    for i in baseline.indices {
                        baseline[i] = (1.0 - alpha) * baseline[i] + alpha * smoothed[i]
                    }
                    currentBaseline = baseline
                }

                if driftStartedAt != nil || alertedForCurrentDrift {
                    if recoveryStartedAt == nil {
                        recoveryStartedAt = timestamp
                    }
                    if timestamp - (recoveryStartedAt ?? timestamp) >= configuration.recoverySustainSeconds {
                        driftStartedAt = nil
                        recoveryStartedAt = nil
                        alertedForCurrentDrift = false
                    }
                }
            } else {
                recoveryStartedAt = nil
            }
            transition(to: .monitoring(score: score), events: &events)
        }

        return events
    }

    /// User tapped "This is fine": re-center baseline toward current pose and slightly widen tolerance.
    public mutating func recordThisIsFine() {
        fineFeedbackCount += 1
        if let latest = lastSmoothedVector {
            if let existing = currentBaseline {
                currentBaseline = zip(existing, latest).map { 0.5 * $0 + 0.5 * $1 }
            } else {
                currentBaseline = latest
            }
        }
        configuration.toleranceBands = configuration.toleranceBands.map { min($0 * 1.10, 0.60) }
        driftStartedAt = nil
        recoveryStartedAt = nil
        alertedForCurrentDrift = false
        if configuration.enabled {
            state = .monitoring(score: 0)
        }
    }

    /// User tapped "Wrong" (confirming drift notice was accurate or needs tighter sensitivity).
    public mutating func recordWrong() {
        wrongFeedbackCount += 1
        configuration.toleranceBands = configuration.toleranceBands.map { max($0 * 0.92, 0.04) }
    }

    /// Emphasizes forward-head direction: larger face/ear scale, lower neck height, downward pitch.
    private func computeDirectionalDriftScore(sample: [Double], baseline: [Double]) -> Double {
        guard sample.count == 3, baseline.count == 3, configuration.toleranceBands.count == 3 else {
            return 0
        }
        // 1. Scale increase (head closer to screen)
        let dScale = max(0, sample[0] - baseline[0]) / max(1e-6, configuration.toleranceBands[0])
        // 2. Neck height drop (ear/head dropping toward shoulders)
        let dNeck = max(0, baseline[1] - sample[1]) / max(1e-6, configuration.toleranceBands[1])
        // 3. Pitch magnitude shift (head tilting down/up away from neutral)
        let dPitch = abs(sample[2] - baseline[2]) / max(1e-6, configuration.toleranceBands[2])

        return sqrt((dScale * dScale + dNeck * dNeck + dPitch * dPitch) / 3.0)
    }

    private mutating func transition(to newState: DriftState, events: inout [DriftEvent]) {
        guard state != newState else { return }
        let old = state
        state = newState
        events.append(.stateChanged(from: old, to: newState))
    }
}
