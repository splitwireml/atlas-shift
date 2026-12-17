import Foundation

/// A normalized 2D image point in Vision coordinates (`[0, 1]`, origin bottom-left).
public struct Point2D: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: Point2D) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return sqrt(dx * dx + dy * dy)
    }

    public func midpoint(with other: Point2D) -> Point2D {
        Point2D(x: (x + other.x) * 0.5, y: (y + other.y) * 0.5)
    }
}

/// A single detected 2D body joint with confidence score in `0...1`.
public struct JointSample: Codable, Hashable, Sendable {
    public var point: Point2D
    public var confidence: Double

    public init(point: Point2D, confidence: Double) {
        self.point = point
        self.confidence = confidence
    }
}

/// Face orientation and bounding box summary from Vision face detection.
public struct FaceSample: Codable, Hashable, Sendable {
    public var boundingBoxWidth: Double
    public var boundingBoxHeight: Double
    public var pitchRadians: Double
    public var yawRadians: Double
    public var rollRadians: Double
    public var confidence: Double

    public init(
        boundingBoxWidth: Double,
        boundingBoxHeight: Double,
        pitchRadians: Double,
        yawRadians: Double,
        rollRadians: Double,
        confidence: Double
    ) {
        self.boundingBoxWidth = boundingBoxWidth
        self.boundingBoxHeight = boundingBoxHeight
        self.pitchRadians = pitchRadians
        self.yawRadians = yawRadians
        self.rollRadians = rollRadians
        self.confidence = confidence
    }
}

/// Optional Tier 2 3D body pose summary (angles in radians).
public struct Pose3DSample: Codable, Hashable, Sendable {
    public var neckForwardAngleRadians: Double
    public var torsoReclineRadians: Double
    /// Optional signed head-vs-torso change from a separately calibrated depth check.
    public var depthHeadChangeRadians: Double? = nil
    public var confidence: Double

    public init(
        neckForwardAngleRadians: Double,
        torsoReclineRadians: Double,
        confidence: Double
    ) {
        self.neckForwardAngleRadians = neckForwardAngleRadians
        self.torsoReclineRadians = torsoReclineRadians
        self.confidence = confidence
    }
}

/// Numerical upper-body pose and face observation extracted from one camera frame.
/// Contains no pixel or image data.
public struct BodyPoseSample: Codable, Hashable, Sendable {
    public var timestamp: TimeInterval
    public var nose: JointSample?
    public var leftEye: JointSample?
    public var rightEye: JointSample?
    public var leftEar: JointSample?
    public var rightEar: JointSample?
    public var neck: JointSample?
    public var leftShoulder: JointSample?
    public var rightShoulder: JointSample?
    public var face: FaceSample?
    public var pose3D: Pose3DSample?
    public var poseLatencyMs: Double?

    public init(
        timestamp: TimeInterval,
        nose: JointSample? = nil,
        leftEye: JointSample? = nil,
        rightEye: JointSample? = nil,
        leftEar: JointSample? = nil,
        rightEar: JointSample? = nil,
        neck: JointSample? = nil,
        leftShoulder: JointSample? = nil,
        rightShoulder: JointSample? = nil,
        face: FaceSample? = nil,
        pose3D: Pose3DSample? = nil,
        poseLatencyMs: Double? = nil
    ) {
        self.timestamp = timestamp
        self.nose = nose
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.leftEar = leftEar
        self.rightEar = rightEar
        self.neck = neck
        self.leftShoulder = leftShoulder
        self.rightShoulder = rightShoulder
        self.face = face
        self.pose3D = pose3D
        self.poseLatencyMs = poseLatencyMs
    }

    /// Returns true if any tracked upper-body joint or face meets the presence confidence threshold.
    public func isPersonPresent(minConfidence: Double = 0.2) -> Bool {
        if let face, face.confidence >= minConfidence {
            return true
        }
        let joints: [JointSample?] = [
            nose, leftEye, rightEye, leftEar, rightEar, neck, leftShoulder, rightShoulder
        ]
        return joints.contains { ($0?.confidence ?? 0) >= minConfidence }
    }
}

/// Swappable pose provider abstraction (Apple Vision 2D/3D, Core ML fallback, or recorded trace).
public protocol PoseSource: Sendable {
    func nextSample() async throws -> BodyPoseSample?
}
