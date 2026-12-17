import Foundation
import Vision
import simd

/// Upper-body joint estimates in camera-aligned coordinates centered at the
/// shoulder center. Positive Z points toward the lens. No metric claims.
struct Skeleton: Sendable {
    typealias Point = SIMD3<Double>
    let spine, left, right, head: Point
    let crown, nose: Point?
    let neck = Point.zero  // Shoulder center is our neck-base proxy.
    let tilt: Double
    let headAngle: Double

    init?(spine: Point, left: Point, right: Point, head: Point, crown: Point? = nil, nose: Point? = nil) {
        guard [spine, left, right, head, crown, nose].compactMap({ $0 }).allSatisfy({ simd_length($0).isFinite }),
              spine.y < -0.015, head.y > 0.015, (crown?.y ?? .infinity) > head.y,
              simd_distance(left, right) > 0.08 else { return nil }
        self.spine = spine
        self.left = left
        self.right = right
        self.head = head
        self.crown = crown
        self.nose = nose
        tilt = atan2(-spine.z, -spine.y)*180 / .pi
        // Subtract torso lean. A rigid rotation of the upper body in the
        // sagittal plane should not increase the relative head angle.
        headAngle = atan2(head.z, head.y)*180 / .pi - tilt
    }

    var angles: Angles { Angles(torso: tilt, head: headAngle) }

    // Weak perspective. X/Y are measured in shoulder spans. Relative inverse
    // depth lacks metric scale, so use an explicit, fixed gain for Z. Only
    // compare changes within this method, never absolute angles across models.
    static func lift(_ body: Body, joints: [Landmark], map: DepthMap) -> Skeleton? {
        let span = body.shoulders
        let origin = body.neckBase
        guard map.spread > 0.0001, joints.count >= 7,
              [3,4].allSatisfy({ joints[$0].score > 0.27 && map.image.contains(joints[$0].point) })
        else { return nil }
        let radius = max(2, Int(span/map.image.width*Double(map.width)*0.025))
        let earL = joints[3].point, earR = joints[4].point
        // The center of a collar can have radically different depth from
        // the chest. Require support on at least two chest patches.
        let chest = body.chestPatches.compactMap { map.patch($0, radius: radius) }
        guard chest.count >= 2, let chestZ = chest.median,
              let l = map.patch(body.inner(body.left), radius: radius),
              let r = map.patch(body.inner(body.right), radius: radius),
              let a = map.patch(body.cheek(earL), radius: radius),
              let b = map.patch(body.cheek(earR), radius: radius),
              let n = map.patch(body.nose, radius: radius),
              abs(l-r) < 0.55*map.spread, abs(a-b) < 0.55*map.spread,
              (0.16...0.8).contains(abs(earL.x-earR.x)/span) else { return nil }
        let shoulderZ = (l+r)/2
        guard [chestZ, a, b, n].allSatisfy({ abs($0-shoulderZ) < 1.5*map.spread }) else { return nil }
        func liftPoint(_ p: CGPoint, _ z: Double) -> Point {
            Point((p.x-origin.x)/span, (origin.y-p.y)/span, 0.4*(z-shoulderZ)/map.spread)
        }
        return Skeleton(spine: liftPoint(body.chest, chestZ),
                        left: liftPoint(body.left, l), right: liftPoint(body.right, r),
                        head: (liftPoint(earL, a)+liftPoint(earR, b))/2, nose: liftPoint(body.nose, n))
    }

    // Reuse the selected person's framing instead of running another
    // detector. Place the face high in a padded, upright full-person crop.
    static func blazeCrop(_ body: Body) -> CGRect {
        let side = 4.6*body.shoulders
        return CGRect(x: body.neckBase.x-side/2, y: body.nose.y-0.18*side, width: side, height: side)
    }

    static func blaze(_ data: Data, crop: CGRect, body: Body) -> Skeleton? {
        let v = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard v.count == 39*5+1+39*3, v.allSatisfy(\.isFinite) else { return nil }
        // The image head supplies visibility/presence logits and association
        // only. All XYZ joints come from the network's separate world head.
        func projection(_ i: Int) -> CGPoint {
            CGPoint(x: crop.minX+Double(v[5*i])*crop.width/256,
                    y: crop.minY+Double(v[5*i+1])*crop.height/256)
        }
        let nose = projection(0)
        guard v[195] >= 0.5,
              [0,7,8,11,12].allSatisfy({ v[5*$0+3] > 0 && v[5*$0+4] > 0 }),
              hypot(nose.x-body.nose.x, nose.y-body.nose.y) < 0.3*body.shoulders else { return nil }
        func world(_ i: Int) -> Point {
            let k = 196+3*i
            return Point(Double(v[k]), -Double(v[k+1]), -Double(v[k+2]))
        }
        let center = (world(11)+world(12))/2
        // The cutout ends at the chest. Hips are extrapolated by the
        // network. Use a midpoint on that axis and label it as inferred.
        let hips = (world(23)+world(24))/2
        return Skeleton(spine: (hips-center)/2, left: world(11)-center, right: world(12)-center,
                        head: (world(7)+world(8))/2-center, nose: world(0)-center)
    }

    static func estimate(_ image: CGImage, body: Body) -> Skeleton? {
        let request = VNDetectHumanBodyPose3DRequest()
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
            guard let obs = request.results?.first, obs.confidence > 0 else { return nil }
            let projected = try obs.pointInImage(.centerHead)
            let area = body.subjectCrop
            guard hypot(area.minX+projected.x*area.width-body.nose.x,
                        area.minY+(1-projected.y)*area.height-body.nose.y) < 0.36*body.shoulders else { return nil }
            // Transform root-relative joints into the same axes as the camera
            // projection. Camera-relative translations alone omit its rotation.
            func position(_ name: VNHumanBodyPose3DObservation.JointName) throws -> Point {
                let local = try obs.recognizedPoint(name).position.columns.3
                let p = obs.cameraOriginMatrix * local
                return Point(Double(p.x), Double(p.y), -abs(Double(p.z)))
            }
            let origin = try position(.centerShoulder)
            return try Skeleton(spine: position(.spine)-origin, left: position(.leftShoulder)-origin,
                                right: position(.rightShoulder)-origin, head: position(.centerHead)-origin,
                                crown: position(.topHead)-origin)
        } catch { return nil }
    }
}
