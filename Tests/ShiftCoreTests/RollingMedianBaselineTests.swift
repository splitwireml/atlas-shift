import Foundation
import ShiftCore
import Testing

@Suite("RollingMedianBaseline")
struct RollingMedianBaselineTests {
    @Test("Computes exact odd and even component-wise medians")
    func oddAndEvenMedians() {
        var baseline = RollingMedianBaseline(windowDuration: 120)
        baseline.append([1.0, 10.0], at: 0)
        baseline.append([3.0, 30.0], at: 3)
        baseline.append([2.0, 20.0], at: 6)

        let oddMedian = baseline.median()
        #expect(oddMedian == [2.0, 20.0])

        baseline.append([4.0, 40.0], at: 9)
        let evenMedian = baseline.median()
        #expect(evenMedian == [2.5, 25.0])
    }

    @Test("Evicts samples older than windowDuration and rejects single outlier")
    func windowEvictionAndOutlierResistance() {
        var baseline = RollingMedianBaseline(windowDuration: 120)
        baseline.append([100.0], at: 0)
        baseline.append([1.0], at: 30)
        baseline.append([1.1], at: 60)
        baseline.append([0.9], at: 90)
        // At t=125, t=0 is outside [5, 125] and evicted.
        baseline.append([1.0], at: 125)

        #expect(baseline.count == 4)
        let med = baseline.median()?.first ?? 0
        #expect(abs(med - 1.0) < 0.1)
    }

    @Test("Scaled RMS distance returns expected normalized magnitude")
    func scaledDistanceCalculation() {
        let d0 = scaledRMSDistance(from: [1.0, 2.0], baseline: [1.0, 2.0], bands: [0.5, 0.5])
        #expect(d0 == 0)

        let d1 = scaledRMSDistance(from: [1.5, 2.5], baseline: [1.0, 2.0], bands: [0.5, 0.5])
        #expect(abs(d1 - 1.0) < 1e-9)

        let d2 = scaledRMSDistance(from: [2.0, 3.0], baseline: [1.0, 2.0], bands: [0.5, 0.5])
        #expect(abs(d2 - 2.0) < 1e-9)
    }
}
