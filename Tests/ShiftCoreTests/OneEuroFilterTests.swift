import Foundation
import ShiftCore
import Testing

@Suite("OneEuroFilter")
struct OneEuroFilterTests {
    @Test("Constant input remains exact")
    func constantInput() {
        var filter = OneEuroFilter(minCutoff: 0.12, beta: 0.8, dCutoff: 0.5)
        for step in 0..<10 {
            let output = filter.filter(0.42, at: Double(step) * 3.0)
            #expect(abs(output - 0.42) < 1e-9)
        }
    }

    @Test("High-frequency jitter is attenuated while still")
    func jitterAttenuation() {
        var filter = OneEuroFilter(minCutoff: 0.08, beta: 0.5, dCutoff: 0.5)
        var outputs: [Double] = []
        for step in 0..<20 {
            let jitter = (step.isMultiple(of: 2) ? 0.05 : -0.05)
            outputs.append(filter.filter(1.0 + jitter, at: Double(step) * 3.0))
        }
        let maxDeviation = outputs.dropFirst().map { abs($0 - 1.0) }.max() ?? 1.0
        #expect(maxDeviation < 0.045)
    }

    @Test("Step change responds quickly without excessive lag")
    func stepResponse() {
        var filter = OneEuroFilter(minCutoff: 0.12, beta: 0.8, dCutoff: 0.5)
        for step in 0..<5 {
            _ = filter.filter(0.0, at: Double(step) * 3.0)
        }
        let afterOne = filter.filter(1.0, at: 15.0)
        let afterTwo = filter.filter(1.0, at: 18.0)
        #expect(afterOne > 0.65)
        #expect(afterTwo > 0.85)
    }

    @Test("Non-positive dt and reset are handled safely")
    func nonPositiveDtAndReset() {
        var filter = OneEuroFilter()
        let first = filter.filter(0.5, at: 10.0)
        #expect(first == 0.5)
        let duplicate = filter.filter(9.0, at: 10.0)
        #expect(duplicate == 0.5)

        filter.reset()
        let afterReset = filter.filter(2.0, at: 10.0)
        #expect(afterReset == 2.0)
    }
}
