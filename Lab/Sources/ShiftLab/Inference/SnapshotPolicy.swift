import Foundation

/// Numeric state only. Time is measured in seconds, not in camera frames.
/// A steady sequence supplies a personal reference for occasional depth checks.
struct SnapshotPolicy {
    enum Request: Equatable { case none, calibrate, verify }

    private var recent: [Reading] = []
    private var reference: Reading?
    private var lastTime: TimeInterval?
    private var lastDepth: TimeInterval?
    private var calibratedAt: TimeInterval?

    mutating func request(_ current: Reading, at time: TimeInterval) -> Request {
        if let lastTime, time <= lastTime || time-lastTime > 150 { self = Self() }
        lastTime = time
        guard current.angles[.blaze] != nil else {
            recent.removeAll()
            return .none
        }
        recent.append(current)
        if recent.count > 3 { recent.removeFirst() }
        // Rate limit failed requests too. Never retry on a second frame.
        if let lastDepth, time-lastDepth < 60 { return .none }
        if let reference, ambiguous(current, vs: reference) {
            lastDepth = time
            return .verify
        }
        if let calibratedAt, time-calibratedAt < 600 { return .none }
        guard recent.count == 3, let center = Reading.reference(recent),
              recent.allSatisfy({ !ambiguous($0, vs: center) }) else { return .none }
        lastDepth = time
        return .calibrate
    }

    private func ambiguous(_ reading: Reading, vs base: Reading) -> Bool {
        let c = Comparison(reading, vs: base)
        guard let change = c.changes[.blaze] else { return true }
        // Both whole-body scale and head-only scale can mimic a lean.
        return abs(c.eyeChange - c.shoulderChange) > 0.06 ||
            abs(change.head) > 7 || abs(change.torso) > 6 ||
            abs(c.shoulderChange) > 0.08
    }

    /// Keep each model's reference separate. No angles are averaged across
    /// models and a skipped or failed check supplies no confirmation.
    mutating func record(_ lifted: Angles, for request: Request) -> Double? {
        switch request {
        case .calibrate:
            reference = Reading.reference(recent)
            reference?.angles[.lifted] = lifted
            calibratedAt = lastTime
            return nil
        case .verify:
            guard let neutral = reference?.angles[.lifted] else { return nil }
            return lifted.change(from: neutral).head * .pi / 180
        case .none:
            return nil
        }
    }
}
