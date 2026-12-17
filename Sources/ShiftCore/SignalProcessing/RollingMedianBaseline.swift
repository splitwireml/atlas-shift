import Foundation

/// Maintains a rolling time-windowed component-wise median baseline over fixed-width feature vectors.
public struct RollingMedianBaseline: Sendable, Equatable {
    private struct Sample: Sendable, Equatable {
        let timestamp: TimeInterval
        let vector: [Double]
    }

    public let windowDuration: TimeInterval
    private var samples: [Sample] = []

    public init(windowDuration: TimeInterval = 120.0) {
        self.windowDuration = max(1.0, windowDuration)
    }

    public var count: Int {
        samples.count
    }

    public var spanDuration: TimeInterval {
        guard let first = samples.first, let last = samples.last else { return 0 }
        return max(0, last.timestamp - first.timestamp)
    }

    public mutating func append(_ vector: [Double], at timestamp: TimeInterval) {
        guard !vector.isEmpty else { return }
        if let last = samples.last, timestamp < last.timestamp {
            // Non-monotonic timestamp resets the window cleanly
            samples.removeAll(keepingCapacity: true)
        }
        samples.append(Sample(timestamp: timestamp, vector: vector))
        evictExpired(relativeTo: timestamp)
    }

    public func median() -> [Double]? {
        guard let first = samples.first else { return nil }
        let dimension = first.vector.count
        guard dimension > 0 else { return nil }

        var result = [Double]()
        result.reserveCapacity(dimension)

        for idx in 0..<dimension {
            var values = samples.compactMap { sample -> Double? in
                guard idx < sample.vector.count else { return nil }
                return sample.vector[idx]
            }
            guard !values.isEmpty else { return nil }
            values.sort()
            let mid = values.count / 2
            if values.count.isMultiple(of: 2) {
                result.append((values[mid - 1] + values[mid]) * 0.5)
            } else {
                result.append(values[mid])
            }
        }
        return result
    }

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    private mutating func evictExpired(relativeTo now: TimeInterval) {
        let cutoff = now - windowDuration
        while let first = samples.first, first.timestamp < cutoff {
            samples.removeFirst()
        }
    }
}

/// Computes root-mean-square normalized distance between a feature vector and a baseline
/// using per-channel tolerance bands. A value > 1.0 indicates a meaningful change.
public func scaledRMSDistance(
    from sample: [Double],
    baseline: [Double],
    bands: [Double]
) -> Double {
    let count = min(sample.count, min(baseline.count, bands.count))
    guard count > 0 else { return 0 }

    var sumSquares = 0.0
    var activeChannels = 0
    for i in 0..<count {
        let band = bands[i]
        guard band > 1e-9, sample[i].isFinite, baseline[i].isFinite else { continue }
        let normalized = (sample[i] - baseline[i]) / band
        sumSquares += normalized * normalized
        activeChannels += 1
    }
    guard activeChannels > 0 else { return 0 }
    return sqrt(sumSquares / Double(activeChannels))
}
