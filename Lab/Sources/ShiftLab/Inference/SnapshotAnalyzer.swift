#if SHIFT_SNAPSHOTS
import CoreGraphics
import Foundation
import ShiftCore

/// The capture actor owns this value. Only numeric references survive a
/// snapshot. In particular, no CVPixelBuffer, Vision request or ORT session
/// is retained during the 10–60 second sleep.
package struct SnapshotAnalyzer: Sendable {
    private var policy = SnapshotPolicy()
    private var anchor: SubjectAnchor?
    private var misses = 0
    private let directory: URL
    package private(set) var depthChecks = 0

    package init?(directory: URL? = Bundle.main.resourceURL) {
        guard let directory, ["pose", "blazepose", "depth"].allSatisfy({
            FileManager.default.isReadableFile(atPath: directory.appendingPathComponent($0+".onnx").path)
        }) else { return nil }
        self.directory = directory
    }

    package mutating func reset() {
        policy = SnapshotPolicy()
        anchor = nil
        misses = 0
    }

    package mutating func analyze(_ image: CGImage, timestamp: TimeInterval,
                                  checkDrift: Bool) throws -> BodyPoseSample {
        try autoreleasepool {
            try Task.checkCancellation()
            let start = ProcessInfo.processInfo.systemUptime
            let pipeline = try PosePipeline(directory: directory)
            let detection = try pipeline.detect(image, prior: anchor)
            var sample = BodyPoseSample(timestamp: timestamp)
            if let face = detection.face {
                sample.face = FaceSample(boundingBoxWidth: face.boundingBox.width,
                                         boundingBoxHeight: face.boundingBox.height,
                                         pitchRadians: face.pitch?.doubleValue ?? 0,
                                         yawRadians: face.yaw?.doubleValue ?? 0,
                                         rollRadians: face.roll?.doubleValue ?? 0,
                                         confidence: Double(face.confidence))
            }
            guard let body = detection.body else {
                misses += 1
                if misses >= 2 { reset() }
                return sample
            }
            misses = 0
            let bounds = image.bounds
            func joint(_ p: CGPoint, confidence: Double) -> JointSample {
                JointSample(point: Point2D(x: p.x/bounds.width, y: 1-p.y/bounds.height),
                            confidence: min(1, max(0, confidence)))
            }
            func landmark(_ i: Int) -> JointSample? {
                let lm = detection.joints[i]
                guard bounds.contains(lm.point), lm.score.isFinite else { return nil }
                return joint(lm.point, confidence: lm.score)
            }
            sample.nose = landmark(0)
            sample.leftEye = landmark(1)
            sample.rightEye = landmark(2)
            sample.leftEar = landmark(3)
            sample.rightEar = landmark(4)
            sample.leftShoulder = landmark(5)
            sample.rightShoulder = landmark(6)
            let confidence = min(sample.leftShoulder?.confidence ?? 0, sample.rightShoulder?.confidence ?? 0)
            sample.neck = joint(body.neckBase, confidence: confidence)

            try Task.checkCancellation()
            if !checkDrift { policy = SnapshotPolicy() }
            if let cutout = detection.cutout {
                anchor = SubjectAnchor(body)
                let blaze = pipeline.blaze(cutout)
                let reading = Reading(eyes: body.eyes/bounds.width, shoulders: body.shoulders/bounds.width,
                                      depth: nil, angles: blaze.map { [.blaze: $0.angles] } ?? [:])
                if let blaze {
                    sample.pose3D = Pose3DSample(neckForwardAngleRadians: blaze.headAngle * .pi / 180,
                                                torsoReclineRadians: -blaze.tilt * .pi / 180,
                                                confidence: confidence)
                }
                // Depth can only affect opt-in drift detection. Skip the
                // expensive pass if the lift cannot use the ears or chest.
                if checkDrift, min(sample.leftEar?.confidence ?? 0, sample.rightEar?.confidence ?? 0) > 0.27,
                   cutout.mask.contains(body.chest) {
                    let request = policy.request(reading, at: timestamp)
                    if request != .none {
                        try Task.checkCancellation()
                        depthChecks += 1
                        if let map = try? pipeline.depth(cutout),
                           let lifted = Skeleton.lift(body, joints: detection.joints, map: map) {
                            sample.pose3D?.depthHeadChangeRadians = policy.record(lifted.angles, for: request)
                        }
                    }
                }
            }
            sample.poseLatencyMs = (ProcessInfo.processInfo.systemUptime-start)*1000
            return sample
        }
    }
}
#endif
