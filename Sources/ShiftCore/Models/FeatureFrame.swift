import Foundation

/// Normalized stillness and Tier-1 drift features extracted from a single `BodyPoseSample`.
public struct FeatureFrame: Codable, Equatable, Sendable {
    public var timestamp: TimeInterval
    public var shoulderWidth: Double

    // Five stillness features (all normalized by shoulder width)
    public var headRelX: Double
    public var headRelY: Double
    public var shoulderTilt: Double
    public var shoulderCenterX: Double
    public var shoulderCenterY: Double

    // Three Tier-1 drift features
    public var headToShoulderScale: Double?
    public var neckHeight: Double
    public var facePitch: Double?

    // Optional Tier-2 3D signal
    public var neckForwardAngle3D: Double?

    public var averageConfidence: Double

    public init(
        timestamp: TimeInterval,
        shoulderWidth: Double,
        headRelX: Double,
        headRelY: Double,
        shoulderTilt: Double,
        shoulderCenterX: Double,
        shoulderCenterY: Double,
        headToShoulderScale: Double?,
        neckHeight: Double,
        facePitch: Double?,
        neckForwardAngle3D: Double? = nil,
        averageConfidence: Double
    ) {
        self.timestamp = timestamp
        self.shoulderWidth = shoulderWidth
        self.headRelX = headRelX
        self.headRelY = headRelY
        self.shoulderTilt = shoulderTilt
        self.shoulderCenterX = shoulderCenterX
        self.shoulderCenterY = shoulderCenterY
        self.headToShoulderScale = headToShoulderScale
        self.neckHeight = neckHeight
        self.facePitch = facePitch
        self.neckForwardAngle3D = neckForwardAngle3D
        self.averageConfidence = averageConfidence
    }

    /// Five-element stillness feature vector in canonical detector order.
    public var stillnessVector: [Double] {
        [headRelX, headRelY, shoulderTilt, shoulderCenterX, shoulderCenterY]
    }
}

/// Result of extracting normalized features from a `BodyPoseSample`.
public enum FeatureExtractionResult: Equatable, Sendable {
    case valid(FeatureFrame)
    case noPerson
    case lowVisibility(reason: String)
}

/// Converts raw `BodyPoseSample` observations into shoulder-width-normalized `FeatureFrame` values.
public struct FeatureExtractor: Sendable {
    public var minJointConfidence: Double
    public var minShoulderWidth: Double

    public init(
        minJointConfidence: Double = 0.35,
        minShoulderWidth: Double = 0.06
    ) {
        self.minJointConfidence = minJointConfidence
        self.minShoulderWidth = minShoulderWidth
    }

    public func extract(from sample: BodyPoseSample) -> FeatureExtractionResult {
        guard sample.isPersonPresent(minConfidence: min(minJointConfidence, 0.2)) else {
            return .noPerson
        }

        guard let leftShoulder = confidentJoint(sample.leftShoulder),
              let rightShoulder = confidentJoint(sample.rightShoulder) else {
            return .lowVisibility(reason: "Shoulders not clearly visible")
        }

        let shoulderWidth = leftShoulder.point.distance(to: rightShoulder.point)
        guard shoulderWidth >= minShoulderWidth, shoulderWidth.isFinite else {
            return .lowVisibility(reason: "Shoulders too narrow or distant")
        }

        guard let headAnchor = resolveHeadAnchor(from: sample) else {
            return .lowVisibility(reason: "Head not clearly visible")
        }

        let shoulderMid = leftShoulder.point.midpoint(with: rightShoulder.point)

        let headRelX = (headAnchor.point.x - shoulderMid.x) / shoulderWidth
        let headRelY = (headAnchor.point.y - shoulderMid.y) / shoulderWidth
        let shoulderTilt = (leftShoulder.point.y - rightShoulder.point.y) / shoulderWidth
        let shoulderCenterX = (shoulderMid.x - 0.5) / shoulderWidth
        let shoulderCenterY = (shoulderMid.y - 0.5) / shoulderWidth

        let leftEar = confidentJoint(sample.leftEar)
        let rightEar = confidentJoint(sample.rightEar)

        let headToShoulderScale: Double?
        if let face = sample.face, face.confidence >= minJointConfidence, face.boundingBoxWidth > 0 {
            headToShoulderScale = face.boundingBoxWidth / shoulderWidth
        } else if let leftEar, let rightEar {
            headToShoulderScale = leftEar.point.distance(to: rightEar.point) / shoulderWidth
        } else {
            headToShoulderScale = nil
        }

        let neckHeight: Double
        if let leftEar, let rightEar {
            let earMid = leftEar.point.midpoint(with: rightEar.point)
            neckHeight = (earMid.y - shoulderMid.y) / shoulderWidth
        } else {
            neckHeight = headRelY
        }

        let facePitch: Double?
        if let face = sample.face, face.confidence >= minJointConfidence {
            facePitch = face.pitchRadians
        } else {
            facePitch = nil
        }

        let avgConfidence = (leftShoulder.confidence + rightShoulder.confidence + headAnchor.confidence) / 3.0

        let frame = FeatureFrame(
            timestamp: sample.timestamp,
            shoulderWidth: shoulderWidth,
            headRelX: headRelX,
            headRelY: headRelY,
            shoulderTilt: shoulderTilt,
            shoulderCenterX: shoulderCenterX,
            shoulderCenterY: shoulderCenterY,
            headToShoulderScale: headToShoulderScale,
            neckHeight: neckHeight,
            facePitch: facePitch,
            neckForwardAngle3D: sample.pose3D?.neckForwardAngleRadians,
            averageConfidence: avgConfidence
        )
        return .valid(frame)
    }

    private func confidentJoint(_ joint: JointSample?) -> JointSample? {
        guard let joint,
              joint.confidence >= minJointConfidence,
              joint.point.x.isFinite,
              joint.point.y.isFinite else {
            return nil
        }
        return joint
    }

    private func resolveHeadAnchor(from sample: BodyPoseSample) -> JointSample? {
        if let nose = confidentJoint(sample.nose) {
            return nose
        }
        if let leftEye = confidentJoint(sample.leftEye),
           let rightEye = confidentJoint(sample.rightEye) {
            return JointSample(
                point: leftEye.point.midpoint(with: rightEye.point),
                confidence: (leftEye.confidence + rightEye.confidence) * 0.5
            )
        }
        if let leftEar = confidentJoint(sample.leftEar),
           let rightEar = confidentJoint(sample.rightEar) {
            return JointSample(
                point: leftEar.point.midpoint(with: rightEar.point),
                confidence: (leftEar.confidence + rightEar.confidence) * 0.5
            )
        }
        if let neck = confidentJoint(sample.neck) {
            return neck
        }
        return nil
    }
}
