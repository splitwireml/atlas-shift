import Foundation
import ShiftCore
import Testing

@Suite("FeatureExtractor")
struct FeatureExtractorTests {
    @Test("Shoulder-width normalization is invariant to subject scale")
    func scaleInvariance() {
        let extractor = FeatureExtractor()
        let small = TestPoseFactory.neutralPose(
            at: 0,
            centerX: 0.5,
            centerY: 0.4,
            shoulderWidth: 0.20,
            headOffsetX: 0.02,
            headOffsetY: 0.20,
            shoulderTiltOffset: 0.01,
            faceWidth: 0.08
        )
        let large = TestPoseFactory.neutralPose(
            at: 3,
            centerX: 0.5,
            centerY: 0.4,
            shoulderWidth: 0.40,
            headOffsetX: 0.04,
            headOffsetY: 0.40,
            shoulderTiltOffset: 0.02,
            faceWidth: 0.16
        )

        guard case .valid(let fSmall) = extractor.extract(from: small),
              case .valid(let fLarge) = extractor.extract(from: large) else {
            Issue.record("Expected both poses to yield valid features")
            return
        }

        #expect(abs(fSmall.headRelX - fLarge.headRelX) < 1e-6)
        #expect(abs(fSmall.headRelY - fLarge.headRelY) < 1e-6)
        #expect(abs(fSmall.shoulderTilt - fLarge.shoulderTilt) < 1e-6)
        #expect(abs((fSmall.headToShoulderScale ?? 0) - (fLarge.headToShoulderScale ?? 0)) < 1e-6)
    }

    @Test("Falls back to eyes/ears when nose is missing")
    func headAnchorFallback() {
        let extractor = FeatureExtractor()
        var pose = TestPoseFactory.neutralPose(at: 0)
        pose.nose = nil

        guard case .valid(let frame) = extractor.extract(from: pose) else {
            Issue.record("Expected eye fallback to produce valid feature frame")
            return
        }
        #expect(frame.headRelY > 0.8)
    }

    @Test("Classifies empty pose as noPerson and missing shoulder as lowVisibility")
    func noPersonVsLowVisibility() {
        let extractor = FeatureExtractor()
        #expect(extractor.extract(from: TestPoseFactory.emptyPose(at: 0)) == .noPerson)

        var oneShoulder = TestPoseFactory.neutralPose(at: 3)
        oneShoulder.rightShoulder = nil
        if case .lowVisibility = extractor.extract(from: oneShoulder) {
            // Expected
        } else {
            Issue.record("Expected lowVisibility when right shoulder is missing")
        }
    }
}
