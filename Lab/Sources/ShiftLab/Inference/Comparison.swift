import Foundation

extension [Double] {
    var median: Double? {
        guard !isEmpty else { return nil }
        let s = sorted()
        return (s[(count-1)/2] + s[count/2]) / 2
    }
}

struct DepthProfile: Sendable {
    let head: Double
    let shoulders: Double

    // The selected person's 5th–95th percentile range cancels a common
    // affine transform without referencing any background or fill pixels.
    init?(nose: Double, shoulders: Double, chest: Double, spread: Double) {
        guard spread.isFinite, spread > 0.0001 else { return nil }
        let h = (nose - chest) / spread
        let s = (shoulders - chest) / spread
        guard abs(h) < 1.5, abs(s) < 1.5 else { return nil }
        self.init(head: h, shoulders: s)
    }

    init(head: Double, shoulders: Double) {
        self.head = head
        self.shoulders = shoulders
    }
}

enum Method: String, CaseIterable, Sendable {
    case lifted = "RTMPose + depth"
    case apple = "Apple 3D"
    case blaze = "BlazePose"

    var detail: String {
        switch self {
        case .lifted: "Relative depth"
        case .apple: "Vision 3D"
        case .blaze: "Inferred hips"
        }
    }
}

struct Angles: Sendable {
    let torso, head: Double

    func change(from baseline: Self) -> Self {
        Self(torso: torso-baseline.torso, head: head-baseline.head)
    }

    var torsoLabel: String {
        if torso < -6 { return "Recline" }
        if torso > 6 { return "Lean forward" }
        return "Torso steady"
    }

    var headLabel: String {
        if head > 7 { return "Head forward" }
        if head < -7 { return "Head back" }
        return "Head steady"
    }
}

struct Reading: Sendable {
    // Widths are fractions of the image width. Retain both instead of dividing
    // one by the other and losing common-scale motion.
    let eyes: Double
    let shoulders: Double
    let depth: DepthProfile?
    var gap: Double? = nil // Always relative to shoulders, including tight crops.

    var angles: [Method: Angles] = [:]

    static func reference(_ samples: [Reading]) -> Reading? {
        guard let eyes = samples.map(\.eyes).median, let shoulders = samples.map(\.shoulders).median else { return nil }
        let depth = samples.compactMap(\.depth)
        let gaps = samples.compactMap(\.gap)
        let quorum = samples.count / 2 + 1
        var angles: [Method: Angles] = [:]
        for method in Method.allCases {
            let values = samples.compactMap { $0.angles[method] }
            if values.count >= quorum, let t = values.map(\.torso).median, let h = values.map(\.head).median {
                angles[method] = Angles(torso: t, head: h)
            }
        }
        var profile: DepthProfile?
        if depth.count >= quorum, let h = depth.map(\.head).median, let s = depth.map(\.shoulders).median {
            profile = DepthProfile(head: h, shoulders: s)
        }
        return Reading(eyes: eyes, shoulders: shoulders, depth: profile,
                       gap: gaps.count >= quorum ? gaps.median : nil,
                       angles: angles)
    }
}

struct Comparison {
    let eyeChange: Double
    let shoulderChange: Double
    let headDelta: Double?
    let shoulderDelta: Double?
    let gapDelta: Double?
    let changes: [Method: Angles]

    init(_ frame: Reading, vs baseline: Reading) {
        eyeChange = frame.eyes / baseline.eyes - 1
        shoulderChange = frame.shoulders / baseline.shoulders - 1
        headDelta = frame.depth.flatMap { d in baseline.depth.map { d.head - $0.head } }
        shoulderDelta = frame.depth.flatMap { d in baseline.depth.map { d.shoulders - $0.shoulders } }
        gapDelta = frame.gap.flatMap { g in baseline.gap.map { g - $0 } }
        changes = frame.angles.reduce(into: [:]) { result, item in
            if let neutral = baseline.angles[item.key] {
                result[item.key] = item.value.change(from: neutral)
            }
        }
    }

    // Exploratory dead bands. Keep scale evidence separate from inferred lean.
    var pose: String {
        if min(eyeChange, shoulderChange) > 0.06 { return "Looks closer" }
        if max(eyeChange, shoulderChange) < -0.06 { return "Looks farther" }
        if eyeChange - shoulderChange > 0.08 { return "Head looks closer" }
        if shoulderChange - eyeChange > 0.08 { return "Head looks farther" }
        return "Near reference"
    }

    var fusion: String {
        guard let h = headDelta, let s = shoulderDelta else {
            guard let gapDelta else { return "Depth unavailable" }
            if gapDelta > 0.09 { return "Head closer to camera" }
            if gapDelta < -0.09 { return "Head farther back" }
            return "Head depth steady"
        }
        if h < -0.08 && s < -0.035 && eyeChange < 0.05 { return "Possible recline" }
        if h > 0.08 && s > 0.035 && eyeChange > -0.05 { return "Possible forward lean" }
        if abs(s) < 0.045 && h - s > 0.09 && eyeChange - shoulderChange > 0.04 {
            return "Head moved forward"
        }
        if abs(h) < 0.065 && abs(s) < 0.045 {
            if abs(eyeChange - shoulderChange) < 0.065 {
                if pose == "Looks farther" { return "Farther as a unit" }
                if pose == "Looks closer" { return "Closer as a unit" }
            }
            if pose == "Near reference" { return "Near reference" }
        }
        return "Mixed evidence"
    }
}
