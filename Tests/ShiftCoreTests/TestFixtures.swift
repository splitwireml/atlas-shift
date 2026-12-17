import Foundation
import ShiftCore

enum TestPoseFactory {
    static func neutralPose(
        at timestamp: TimeInterval,
        centerX: Double = 0.5,
        centerY: Double = 0.35,
        shoulderWidth: Double = 0.30,
        headOffsetX: Double = 0.0,
        headOffsetY: Double = 0.28,
        shoulderTiltOffset: Double = 0.0,
        faceWidth: Double = 0.12,
        facePitchRadians: Double = -0.04,
        confidence: Double = 0.95
    ) -> BodyPoseSample {
        let halfW = shoulderWidth * 0.5
        let leftShoulder = JointSample(
            point: Point2D(x: centerX - halfW, y: centerY + shoulderTiltOffset * 0.5),
            confidence: confidence
        )
        let rightShoulder = JointSample(
            point: Point2D(x: centerX + halfW, y: centerY - shoulderTiltOffset * 0.5),
            confidence: confidence
        )
        let neck = JointSample(
            point: Point2D(x: centerX + headOffsetX * 0.4, y: centerY + headOffsetY * 0.45),
            confidence: confidence
        )
        let nose = JointSample(
            point: Point2D(x: centerX + headOffsetX, y: centerY + headOffsetY),
            confidence: confidence
        )
        let leftEye = JointSample(
            point: Point2D(x: nose.point.x - shoulderWidth * 0.1, y: nose.point.y + 0.03),
            confidence: confidence
        )
        let rightEye = JointSample(
            point: Point2D(x: nose.point.x + shoulderWidth * 0.1, y: nose.point.y + 0.03),
            confidence: confidence
        )
        let leftEar = JointSample(
            point: Point2D(x: nose.point.x - shoulderWidth * 0.22, y: nose.point.y - 0.01),
            confidence: confidence
        )
        let rightEar = JointSample(
            point: Point2D(x: nose.point.x + shoulderWidth * 0.22, y: nose.point.y - 0.01),
            confidence: confidence
        )
        let face = FaceSample(
            boundingBoxWidth: faceWidth,
            boundingBoxHeight: faceWidth * 1.25,
            pitchRadians: facePitchRadians,
            yawRadians: 0.0,
            rollRadians: 0.0,
            confidence: confidence
        )
        return BodyPoseSample(
            timestamp: timestamp,
            nose: nose,
            leftEye: leftEye,
            rightEye: rightEye,
            leftEar: leftEar,
            rightEar: rightEar,
            neck: neck,
            leftShoulder: leftShoulder,
            rightShoulder: rightShoulder,
            face: face,
            pose3D: nil,
            poseLatencyMs: 8.5
        )
    }

    static func emptyPose(at timestamp: TimeInterval) -> BodyPoseSample {
        BodyPoseSample(timestamp: timestamp)
    }
}
