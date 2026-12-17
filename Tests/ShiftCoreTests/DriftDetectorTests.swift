import Foundation
import ShiftCore
import Testing

@Suite("DriftDetector")
struct DriftDetectorTests {
    private let extractor = FeatureExtractor()

    @Test("Baseline settles, sustained forward head triggers one nudge, and This is fine re-baselines")
    func driftLifecycleAndFeedback() {
        var detector = DriftDetector(configuration: DriftConfiguration(
            enabled: true,
            baselineDurationSeconds: 30,
            minimumBaselineSamples: 5,
            driftSustainSeconds: 15,
            recoverySustainSeconds: 6
        ))

        // Collect neutral baseline (t=0...33)
        for t in stride(from: 0.0, through: 33.0, by: 3.0) {
            let pose = TestPoseFactory.neutralPose(at: t, headOffsetY: 0.28, faceWidth: 0.12, facePitchRadians: -0.02)
            _ = detector.process(extractor.extract(from: pose), at: t)
        }
        #expect(detector.currentBaseline != nil)

        // Deliberate forward-head pose: larger face width (closer), lower neck height, downward pitch
        var events: [DriftEvent] = []
        for t in stride(from: 36.0, through: 66.0, by: 3.0) {
            let drifted = TestPoseFactory.neutralPose(
                at: t,
                headOffsetY: 0.19,
                faceWidth: 0.175,
                facePitchRadians: -0.35
            )
            events.append(contentsOf: detector.process(extractor.extract(from: drifted), at: t))
        }

        let alerts = events.filter {
            if case .sendDriftNudge = $0 { return true }
            return false
        }
        #expect(alerts.count == 1)

        detector.recordThisIsFine()
        #expect(detector.fineFeedbackCount == 1)
        if case .monitoring = detector.state {
            // Expected
        } else {
            Issue.record("Expected monitoring state after This is fine")
        }
    }

    @Test("Contradictory depth breaks a pending forward-head alert and cannot trigger one")
    func depthVeto() {
        var detector = DriftDetector(configuration: DriftConfiguration(
            enabled: true, baselineDurationSeconds: 30, minimumBaselineSamples: 5, driftSustainSeconds: 15))
        for t in stride(from: 0.0, through: 30.0, by: 3.0) {
            let pose = TestPoseFactory.neutralPose(at: t)
            let events = detector.process(extractor.extract(from: pose), at: t, depthHeadChange: 0.8)
            #expect(!events.contains { if case .sendDriftNudge = $0 { true } else { false } })
        }
        var alerts: [TimeInterval] = []
        for t in stride(from: 33.0, through: 90.0, by: 3.0) {
            let pose = TestPoseFactory.neutralPose(at: t, headOffsetY: 0.16, faceWidth: 0.21, facePitchRadians: -0.45)
            let events = detector.process(extractor.extract(from: pose), at: t, depthHeadChange: t == 45 ? -0.3 : nil)
            if events.contains(where: { if case .sendDriftNudge = $0 { true } else { false } }) { alerts.append(t) }
        }
        #expect(alerts.count == 1)
        #expect((alerts.first ?? 0) >= 63)
    }

    @Test("Neutral variation produces zero drift alerts")
    func normalWorkNoAlerts() {
        var detector = DriftDetector(configuration: DriftConfiguration(
            enabled: true,
            baselineDurationSeconds: 30,
            minimumBaselineSamples: 5,
            driftSustainSeconds: 15
        ))

        var events: [DriftEvent] = []
        for t in stride(from: 0.0, through: 180.0, by: 3.0) {
            let tinySway = sin(t * 0.1) * 0.005
            let pose = TestPoseFactory.neutralPose(
                at: t,
                headOffsetY: 0.28 + tinySway,
                faceWidth: 0.12 + tinySway * 0.2,
                facePitchRadians: -0.02 + tinySway
            )
            events.append(contentsOf: detector.process(extractor.extract(from: pose), at: t))
        }

        let alerts = events.filter {
            if case .sendDriftNudge = $0 { return true }
            return false
        }
        #expect(alerts.isEmpty)
    }
}
