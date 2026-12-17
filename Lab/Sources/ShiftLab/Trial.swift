import Foundation

/// The prompts label a trial. They are never provided to the classifier.
struct Trial {
    enum Step: String, CaseIterable {
        case neutral = "Neutral"
        case recline = "Recline"
        case chair = "Slide back"
        case lean = "Lean forward"
        case head = "Head forward"

        var instruction: String {
            switch self {
            case .neutral: "Sit in your usual position and face the screen."
            case .recline: "Lean back in your chair without rolling it."
            case .chair: "Sit upright and slide the chair back a little."
            case .lean: "Return to the starting spot and lean your torso forward."
            case .head: "Sit upright and move only your head toward the screen."
            }
        }
    }

    struct Result {
        let step: Step
        let attempts, accepted: Int
        let coverage: [Method: Int]
        let median: Reading?

        // Each method needs three skeletons, half the attempts and a
        // strict majority of the accepted 2D readings.
        static func minimumSkeletons(attempts: Int, accepted: Int) -> Int {
            max(3, (attempts+1)/2, accepted/2+1)
        }

        var minimumSkeletons: Int {
            Self.minimumSkeletons(attempts: attempts, accepted: accepted)
        }
    }

    private var start: TimeInterval
    private var readings: [Reading] = []
    private var attempts = 0
    private(set) var results: [Result] = []
    private(set) var elapsed: TimeInterval = 0

    init(start: TimeInterval) { self.start = start }

    var step: Step? { Step.allCases.dropFirst(results.count).first }
    var progress: String {
        let action = elapsed < 4 ? "Get ready" : "Hold still"
        let seconds = Int(ceil((elapsed < 4 ? 4 : 8)-elapsed))
        return "\(results.count+1) of \(Step.allCases.count)  ·  \(action) for \(seconds)s"
    }

    mutating func receive(_ sample: Reading?, at time: TimeInterval) {
        guard let step, time >= start else { return }
        elapsed = time-start
        guard elapsed >= 4 else { return }
        attempts += 1
        if let sample { readings.append(sample) }
        guard elapsed >= 8 else { return }
        // A single usable frame cannot stand in for an entire hold.
        let enough = readings.count >= 3 && readings.count*2 >= attempts
        let required = Result.minimumSkeletons(attempts: attempts, accepted: readings.count)
        var coverage: [Method: Int] = [:]
        var median = enough ? Reading.reference(readings) : nil
        for method in Method.allCases {
            let count = readings.filter { $0.angles[method] != nil }.count
            coverage[method] = count
            if count < required { median?.angles[method] = nil }
        }
        results.append(Result(step: step, attempts: attempts, accepted: readings.count,
                              coverage: coverage, median: median))
        start = time
        elapsed = 0
        readings.removeAll()
        attempts = 0
    }
}
