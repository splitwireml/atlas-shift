import CoreVideo
import Foundation
import OSLog
import ShiftCore
import Vision
import simd

/// Single-use Sendable wrapper so a `CVPixelBuffer` never escapes the pose step.
final class PixelBufferBox: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer

    init(_ pixelBuffer: CVPixelBuffer) {
        self.pixelBuffer = pixelBuffer
    }
}

/// Runs Apple's built-in Vision 2D body pose and face detection in a single pass
/// (plus optional Tier 2 3D body pose), instrumented with `os_signpost`.
public struct VisionPoseAnalyzer: Sendable {
    private static let signposter = OSSignposter(subsystem: "com.atlas.shift", category: "VisionPose")

    public init() {}

    public func analyze(
        pixelBuffer: CVPixelBuffer,
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        include3D: Bool = false
    ) async throws -> BodyPoseSample {
        let box = PixelBufferBox(pixelBuffer)
        return try await analyze(box: box, timestamp: timestamp, include3D: include3D)
    }

    func analyze(
        box: PixelBufferBox,
        timestamp: TimeInterval,
        include3D: Bool
    ) async throws -> BodyPoseSample {
        let signpostID = Self.signposter.makeSignpostID()
        let intervalState = Self.signposter.beginInterval("PoseAndFace", id: signpostID)
        let startUptime = ProcessInfo.processInfo.systemUptime
        defer {
            Self.signposter.endInterval("PoseAndFace", intervalState)
        }

        // The Swift overlay's HumanBodyPoseObservation.joint(for:) symbol is
        // missing on macOS 15. Use the VN requests shared with the snapshot path.
        let handler = VNImageRequestHandler(cvPixelBuffer: box.pixelBuffer)
        let bodyRequest = VNDetectHumanBodyPoseRequest()
        let faceRequest = VNDetectFaceRectanglesRequest()
        try handler.perform([bodyRequest, faceRequest])

        let points = primaryJoints(from: bodyRequest.results ?? [])
        let primaryFace = selectPrimaryFace(from: faceRequest.results ?? [])

        var pose3D: Pose3DSample?
        if include3D {
            let pose3DRequest = DetectHumanBodyPose3DRequest()
            if let observations3D = try? await ImageRequestHandler(box.pixelBuffer).perform(pose3DRequest),
               let primary3D = observations3D.first {
                pose3D = map3DObservation(primary3D)
            }
        }

        let latencyMs = (ProcessInfo.processInfo.systemUptime - startUptime) * 1000.0

        return BodyPoseSample(
            timestamp: timestamp,
            nose: mapJoint(points[.nose]),
            leftEye: mapJoint(points[.leftEye]),
            rightEye: mapJoint(points[.rightEye]),
            leftEar: mapJoint(points[.leftEar]),
            rightEar: mapJoint(points[.rightEar]),
            neck: mapJoint(points[.neck]),
            leftShoulder: mapJoint(points[.leftShoulder]),
            rightShoulder: mapJoint(points[.rightShoulder]),
            face: primaryFace.map(mapFace),
            pose3D: pose3D,
            poseLatencyMs: latencyMs
        )
    }

    private func primaryJoints(from observations: [VNHumanBodyPoseObservation])
        -> [VNHumanBodyPoseObservation.JointName: VNRecognizedPoint] {
        var best: [VNHumanBodyPoseObservation.JointName: VNRecognizedPoint] = [:]
        var bestScore = -Double.infinity
        for body in observations {
            guard let joints = try? body.recognizedPoints(.all) else { continue }
            var score = Double(body.confidence)
            if let left = joints[.leftShoulder]?.location, let right = joints[.rightShoulder]?.location {
                score += 2 * hypot(left.x - right.x, left.y - right.y)
            }
            if score > bestScore {
                bestScore = score
                best = joints
            }
        }
        return best
    }

    private func selectPrimaryFace(from observations: [VNFaceObservation]) -> VNFaceObservation? {
        guard !observations.isEmpty else { return nil }
        if observations.count == 1 { return observations[0] }
        return observations.max { lhs, rhs in
            let areaL = Double(lhs.boundingBox.width * lhs.boundingBox.height)
            let areaR = Double(rhs.boundingBox.width * rhs.boundingBox.height)
            return areaL < areaR
        }
    }

    private func mapJoint(_ joint: VNRecognizedPoint?) -> JointSample? {
        guard let joint else { return nil }
        return JointSample(
            point: Point2D(x: Double(joint.location.x), y: Double(joint.location.y)),
            confidence: Double(joint.confidence)
        )
    }

    private func mapFace(_ face: VNFaceObservation) -> FaceSample {
        FaceSample(
            boundingBoxWidth: Double(face.boundingBox.width),
            boundingBoxHeight: Double(face.boundingBox.height),
            pitchRadians: face.pitch?.doubleValue ?? 0,
            yawRadians: face.yaw?.doubleValue ?? 0,
            rollRadians: face.roll?.doubleValue ?? 0,
            confidence: Double(face.confidence)
        )
    }

    private func map3DObservation(_ obs: HumanBodyPose3DObservation) -> Pose3DSample? {
        guard let head = obs.joint(for: .centerHead),
              let shoulder = obs.joint(for: .centerShoulder),
              let spine = obs.joint(for: .spine) else {
            return nil
        }

        let headPos = simd_make_float3(head.position.columns.3)
        let shoulderPos = simd_make_float3(shoulder.position.columns.3)
        let spinePos = simd_make_float3(spine.position.columns.3)

        let neckVec = headPos - shoulderPos
        let torsoVec = shoulderPos - spinePos

        let neckLen = simd_length(neckVec)
        let torsoLen = simd_length(torsoVec)
        guard neckLen > 1e-4, torsoLen > 1e-4 else { return nil }

        let neckDir = neckVec / neckLen
        let torsoDir = torsoVec / torsoLen
        let dotVal = max(-1.0, min(1.0, Double(simd_dot(neckDir, torsoDir))))
        let neckAngle = acos(dotVal)
        let vertical = SIMD3<Float>(0, 1, 0)
        let torsoDot = max(-1.0, min(1.0, Double(simd_dot(torsoDir, vertical))))
        let torsoRecline = acos(torsoDot)

        return Pose3DSample(
            neckForwardAngleRadians: neckAngle,
            torsoReclineRadians: torsoRecline,
            confidence: Double(obs.confidence)
        )
    }
}

/// Async stream-backed `PoseSource` wrapping `CameraCaptureActor`.
public actor VisionPoseSource: PoseSource {
    private var buffer: [BodyPoseSample] = []
    private var waiters: [CheckedContinuation<BodyPoseSample?, Never>] = []
    private var isFinished = false
    private var readerTask: Task<Void, Never>?

    public init(captureActor: CameraCaptureActor) async {
        let stream = await captureActor.sampleStream()
        self.readerTask = Task { [weak self] in
            for await sample in stream {
                await self?.enqueue(sample)
            }
            await self?.finish()
        }
    }

    deinit {
        readerTask?.cancel()
    }

    public func nextSample() async throws -> BodyPoseSample? {
        if !buffer.isEmpty {
            return buffer.removeFirst()
        }
        if isFinished {
            return nil
        }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func enqueue(_ sample: BodyPoseSample) {
        if !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            waiter.resume(returning: sample)
        } else {
            buffer.append(sample)
        }
    }

    private func finish() {
        isFinished = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume(returning: nil)
        }
    }
}
