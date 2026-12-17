import Foundation

/// Casiez et al. (2012) One Euro low-pass filter with adaptive cutoff frequency.
/// Smooths high-frequency keypoint jitter while remaining responsive to real posture shifts.
public struct OneEuroFilter: Sendable, Equatable {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double

    private var lastTimestamp: TimeInterval?
    private var lastFilteredValue: Double = 0
    private var lastFilteredDerivative: Double = 0

    public init(
        minCutoff: Double = 0.12,
        beta: Double = 0.8,
        dCutoff: Double = 0.5
    ) {
        self.minCutoff = max(1e-5, minCutoff)
        self.beta = max(0, beta)
        self.dCutoff = max(1e-5, dCutoff)
    }

    public mutating func filter(_ value: Double, at timestamp: TimeInterval) -> Double {
        guard value.isFinite else { return lastFilteredValue }

        guard let previousTime = lastTimestamp else {
            lastTimestamp = timestamp
            lastFilteredValue = value
            lastFilteredDerivative = 0
            return value
        }

        let dt = timestamp - previousTime
        guard dt > 1e-6 else {
            return lastFilteredValue
        }

        let derivative = (value - lastFilteredValue) / dt
        let alphaD = Self.smoothingFactor(dt: dt, cutoff: dCutoff)
        let filteredDerivative = Self.exponentialSmooth(
            current: derivative,
            previous: lastFilteredDerivative,
            alpha: alphaD
        )

        let adaptiveCutoff = minCutoff + beta * abs(filteredDerivative)
        let alpha = Self.smoothingFactor(dt: dt, cutoff: adaptiveCutoff)
        let filteredValue = Self.exponentialSmooth(
            current: value,
            previous: lastFilteredValue,
            alpha: alpha
        )

        lastTimestamp = timestamp
        lastFilteredValue = filteredValue
        lastFilteredDerivative = filteredDerivative
        return filteredValue
    }

    public mutating func reset() {
        lastTimestamp = nil
        lastFilteredValue = 0
        lastFilteredDerivative = 0
    }

    private static func smoothingFactor(dt: TimeInterval, cutoff: Double) -> Double {
        let r = 2.0 * Double.pi * cutoff * dt
        return r / (r + 1.0)
    }

    private static func exponentialSmooth(current: Double, previous: Double, alpha: Double) -> Double {
        alpha * current + (1.0 - alpha) * previous
    }
}

/// Multi-dimensional One Euro filter managing one independent filter per feature channel.
public struct VectorOneEuroFilter: Sendable, Equatable {
    private var filters: [OneEuroFilter]
    public let minCutoff: Double
    public let beta: Double
    public let dCutoff: Double

    public init(
        dimensions: Int,
        minCutoff: Double = 0.12,
        beta: Double = 0.8,
        dCutoff: Double = 0.5
    ) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
        self.filters = (0..<max(0, dimensions)).map { _ in
            OneEuroFilter(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        }
    }

    public mutating func filter(_ vector: [Double], at timestamp: TimeInterval) -> [Double] {
        if filters.count != vector.count {
            filters = (0..<vector.count).map { _ in
                OneEuroFilter(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
            }
        }
        var output = [Double]()
        output.reserveCapacity(vector.count)
        for index in vector.indices {
            output.append(filters[index].filter(vector[index], at: timestamp))
        }
        return output
    }

    public mutating func reset() {
        for index in filters.indices {
            filters[index].reset()
        }
    }
}
