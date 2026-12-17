import Foundation
import CoreGraphics

private func reading(_ scale: Double = 1, head: Double = 0, shoulders: Double = 0,
                     tilt: Double? = nil) -> Reading {
    Reading(eyes: 0.1 * scale, shoulders: 0.42 * scale,
            depth: DepthProfile(head: head, shoulders: shoulders), angles: tilt.map { [.apple: Angles(torso: $0, head: 0)] } ?? [:])
}

func sameSkeletonDifferentDepth() {
    let ref = reading(tilt: 0)
    let chair = Comparison(reading(0.75), vs: ref)
    let recline = Comparison(reading(0.75, head: -0.13, shoulders: -0.07, tilt: -11), vs: ref)
    precondition(chair.pose == recline.pose)
    precondition(chair.fusion == "Farther as a unit")
    precondition(recline.fusion == "Possible recline")
    precondition(recline.changes[.apple]?.torsoLabel == "Recline")
    precondition(Comparison(reading(head: 0.18, shoulders: 0.055), vs: ref).fusion == "Possible forward lean")
    precondition(Comparison(reading(), vs: ref).fusion == "Near reference")
    precondition(Comparison(reading(head: 0.2, shoulders: -0.1), vs: ref).fusion == "Mixed evidence")
}

func depthIsAffineInvariant() {
    let a = DepthProfile(nose: 14, shoulders: 11, chest: 10, spread: 12)!
    let b = DepthProfile(nose: 49, shoulders: 40, chest: 37, spread: 36)!
    precondition(a.head == b.head)
    precondition(a.shoulders == b.shoulders)
    precondition(DepthProfile(nose: 14, shoulders: 11, chest: 10, spread: 0) == nil)
}

func missingEvidenceAndOutliers() {
    let partial = Reading(eyes: 0.1, shoulders: 0.42, depth: nil)
    let ref = Reading.reference([partial, partial, reading(2, tilt: 60)])!
    precondition(ref.eyes == partial.eyes)
    precondition(ref.depth == nil)
    precondition(ref.angles.isEmpty)
    precondition(Comparison(reading(), vs: ref).fusion == "Depth unavailable")
    precondition(Comparison(partial, vs: reading()).changes.isEmpty)
}

func croppedChest() {
    let before = Reading(eyes: 0.08, shoulders: 0.42, depth: nil, gap: 0.2)
    let after = Reading(eyes: 0.07, shoulders: 0.38, depth: nil, gap: 0.05)
    precondition(Comparison(after, vs: before).fusion == "Head farther back")
    precondition(Comparison(before, vs: after).fusion == "Head closer to camera")
    precondition(Comparison(before, vs: before).fusion == "Head depth steady")
    precondition(Comparison(after, vs: reading()).fusion == "Depth unavailable")
}

func guidedTrial() {
    var trial = Trial(start: 0)
    for (i, step) in Trial.Step.allCases.enumerated() {
        precondition(step == trial.step)
        let t = Double(i*8)
        trial.receive(reading(2), at: t+3) // settling time
        for second in 4...8 {
            trial.receive(step == .chair ? nil : reading(), at: t+Double(second))
        }
        precondition(trial.results[i].attempts == 5)
        precondition(trial.results[i].median?.eyes == (step == .chair ? nil : 0.1))
    }
    precondition(trial.step == nil)
}

func testDepthRegions() throws {
    let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
    // A cropped torso must preserve a head/shoulder comparison only.
    let points = [(100,45), (90,35), (110,35), (80,40), (120,40), (50,85), (150,85)]
    let landmarks = points.map { Landmark(point: CGPoint(x: $0.0, y: $0.1), score: 0.7) }
    let body = Body(landmarks, image: rect, face: nil)!
    let values: [Float] = (0..<20_000).map { i in
        if !(40...160).contains(i%200) { return 1 }
        return i/200 < 60 ? 7 : 6
    }
    let mask = SubjectMask(width: 200, height: 100, inside: values.map { $0 > 1 })
    let map = try DepthMap(values.withUnsafeBytes { Data($0) }, mask: mask, width: 200, height: 100)
    let changed = values.map { $0 == 1 ? Float(900) : $0 }
    let altered = try DepthMap(changed.withUnsafeBytes { Data($0) }, mask: mask, width: 200, height: 100)
    precondition(map.low == altered.low && map.spread == altered.spread)
    precondition(map.patch(CGPoint(x: 39,y: 55), radius: 4) == nil)
    precondition(map.patch(CGPoint(x: 40,y: 55), radius: 4) == nil)
    precondition(mask.matches(body, excluding: [CGRect(x: 0, y: 0, width: 20, height: 20)]))
    precondition(!mask.matches(body, excluding: [CGRect(x: 55, y: 25, width: 20, height: 20)]))
    precondition(body.neckBase == CGPoint(x: 100, y: 85))
    let left = CGRect(x: 26, y: 23, width: 48, height: 48)
    let right = CGRect(x: 126, y: 23, width: 48, height: 48)
    let center = CGRect(x: 79, y: 24, width: 42, height: 42)
    precondition(SubjectAnchor.select([left,right], in: rect, prior: nil) == nil)
    precondition(SubjectAnchor.select([left,center], in: rect, prior: nil) == 1)
    precondition(SubjectAnchor.select([left], in: rect, prior: SubjectAnchor(body)) == nil)
    precondition(SubjectAnchor.select([center,left], in: rect, prior: SubjectAnchor(body)) == 0)
    let pair = map.profile(body)
    precondition(Skeleton.lift(body, joints: landmarks, map: map) == nil)
    precondition(pair.torso == nil)
    precondition(pair.gap == 1 && pair.gap == altered.profile(body).gap)
    precondition(Body(Array(landmarks.dropLast()), image: rect, face: nil) == nil)
}

func isolationBeforeInference() throws {
    // The inputs differ at every background pixel, including the silhouette edge.
    let mask = SubjectMask(width: 120, height: 80, inside: (0..<9600).map {
        $0/120 < 66 && $0%120 > 40 && $0%120 < 77
    })
    func tensor(_ fill: CGFloat) throws -> Data {
        let ctx = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: fill, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        ctx.setFillColor(gray: 0.65, alpha: 1)
        ctx.fill(CGRect(x: 41, y: 14, width: 36, height: 66))
        let isolated = try mask.applying(to: ctx.makeImage()!)
        let fixed = try isolated.framed(CGRect(x: -20, y: -30, width: 160, height: 160), size: 128)
        let depth = try fixed.input(fixed.bounds, width: 56, height: 42)
        let blaze = try fixed.input(fixed.bounds, width: 256, height: 256, interleavedRGB: true)
        return depth + blaze
    }
    let dark = try tensor(0), bright = try tensor(1)
    precondition(dark == bright)
    let sampled = mask.sampled(width: 60, height: 40)
    precondition(sampled[30] && !sampled[39*60+30])
    let area = CGRect(x: -20, y: -30, width: 160, height: 160)
    let selected = mask.sampled(width: 160, height: 160, area: area)
    precondition(selected[50*160+75] && !selected[50*160+50] && !selected[20*160+75])
    var values = [Float](repeating: 1, count: 160*160)
    for y in 48...52 { for x in 73...77 { values[y*160+x] = 3 } }
    let map = try DepthMap(values.withUnsafeBytes { Data($0) }, mask: mask, width: 160, height: 160, area: area)
    precondition(map.patch(CGPoint(x: 55, y: 20), radius: 2) == 3)
    precondition(map.patch(CGPoint(x: 55, y: -10), radius: 2) == nil)
}

func headVersusTorso() {
    func pose(_ lean: Double, _ forward: Double) -> Reading {
        let a = lean*Double.pi/180, b = (lean+forward)*Double.pi/180
        let skeleton = Skeleton(spine: .init(0, -0.3*cos(a), -0.3*sin(a)),
                                left: .init(0.18,0,0), right: .init(-0.18,0,0),
                                head: .init(0,0.12*cos(b),0.12*sin(b)), crown: .init(0,0.22,0))!
        return Reading(eyes: 0.1, shoulders: 0.42, depth: nil, angles: [.apple: skeleton.angles])
    }
    let neutral = pose(0, 0)
    let rigid = Comparison(pose(18, 0), vs: neutral)
    precondition(rigid.changes[.apple]?.torsoLabel == "Lean forward" && rigid.changes[.apple]?.headLabel == "Head steady")
    let head = Comparison(pose(0, 15), vs: neutral)
    precondition(head.changes[.apple]?.torsoLabel == "Torso steady" && head.changes[.apple]?.headLabel == "Head forward")
    precondition(Comparison(pose(-11, 12), vs: neutral).changes[.apple]?.headLabel == "Head forward")
    precondition(Comparison(reading(), vs: neutral).changes.isEmpty)
}

func liftedSkeleton() throws {
    let image = CGRect(x: 0, y: 0, width: 200, height: 160)
    let coords = [(100,50),(90,40),(110,40),(80,45),(120,45),(50,85),(150,85)]
    let marks = coords.map { Landmark(point: CGPoint(x: $0.0, y: $0.1), score: 0.8) }
    let body = Body(marks, image: image, face: nil)!
    let mask = SubjectMask(width: 200, height: 160, inside: [Bool](repeating: true, count: 32000))
    func sample(_ lean: Double, _ forward: Double, scale: Float = 1, shift: Float = 0) throws -> Skeleton? {
        // Fixed image landmarks. Only relative Z changes. The top and
        // bottom strips keep P05/P95 at 0/1 before a scale and offset.
        let head = Float(0.5 + tan((lean+forward)*Double.pi/180))
        let chest = Float(0.5 - tan(lean*Double.pi/180)*0.19/0.4)
        var values = [Float](repeating: 0, count: 32000)
        for i in values.indices {
            let y = i/200
            let depth: Float = y < 20 ? 0 : (y < 65 ? head : (y < 95 ? 0.5 : (y < 125 ? chest : 1)))
            values[i] = depth*scale + shift
        }
        let map = try DepthMap(values.withUnsafeBytes { Data($0) }, mask: mask, width: 200, height: 160)
        return Skeleton.lift(body, joints: marks, map: map)
    }
    let neutral = try sample(0, 0)!.angles
    let rigid = try sample(14, 0)!.angles.change(from: neutral)
    let combined = try sample(-12, 16)!.angles.change(from: neutral)
    let rescaled = try sample(-12, 16, scale: 3, shift: 9)!.angles.change(from: neutral)
    precondition(rigid.torsoLabel == "Lean forward" && abs(rigid.head) < 0.001)
    precondition(abs(combined.torso + 12) < 0.001 && abs(combined.head - 16) < 0.001)
    precondition(abs(rescaled.head - combined.head) < 0.001 && abs(rescaled.torso - combined.torso) < 0.001)
}

func worldLandmarks() {
    let marks = [(100,50),(90,40),(110,40),(80,45),(120,45),(50,85),(150,85)].map {
        Landmark(point: CGPoint(x: $0.0, y: $0.1), score: 0.8)
    }
    let body = Body(marks, image: CGRect(x: 0, y: 0, width: 200, height: 160), face: nil)!
    let crop = Skeleton.blazeCrop(body)
    var data = [Float](repeating: 0, count: 313)
    data[195] = 0.95
    data[0] = 128
    data[1] = 0.18*256
    for i in [0,7,8,11,12] {
        data[i*5+3] = 2
        data[i*5+4] = 2
    }
    for i in [7,8,11,12] {
        let j = 196+i*3
        data[j] = i%2 == 1 ? 0.15 : -0.15
        data[j+1] = i < 10 ? -0.6 : -0.45
        data[j+2] = i < 10 ? -0.06 : 0
    }
    func pose() -> Skeleton? {
        Skeleton.blaze(data.withUnsafeBytes { Data($0) }, crop: crop, body: body)
    }
    precondition(pose()?.angles.headLabel == "Head forward")
    data[0] = 12
    precondition(pose() == nil)
    data[0] = 128
    data[7*5+3] = -2
    precondition(pose() == nil)
    data[7*5+3] = 2
    data[195] = 0.1
    precondition(pose() == nil)
    precondition(Skeleton.blaze(Data(), crop: crop, body: body) == nil)
}

func borderlineCoverage() {
    var trial = Trial(start: 0)
    for i in 0..<6 {
        var frame = reading()
        if i < 3 { frame.angles[.lifted] = Angles(torso: 2, head: 1) }
        if i < 4 { frame.angles[.blaze] = Angles(torso: 0, head: 1) }
        trial.receive(frame, at: 4 + 0.8 * Double(i))
    }
    let hold = trial.results[0]
    precondition(hold.attempts == 6 && hold.accepted == 6 && hold.minimumSkeletons == 4)
    precondition(hold.coverage[.lifted] == 3 && hold.median?.angles[.lifted] == nil)
    precondition(hold.coverage[.blaze] == 4 && hold.median?.angles[.blaze] != nil)
    precondition(Trial.Result.minimumSkeletons(attempts: 6, accepted: 5) == 3)
    precondition(Trial.Result.minimumSkeletons(attempts: 9, accepted: 5) == 5)
}

func independentCoverage() {
    var trial = Trial(start: 0)
    for t in 4...8 {
        var frame = reading()
        frame.angles[.lifted] = Angles(torso: 0, head: 0)
        if t < 6 { frame.angles[.apple] = Angles(torso: 12, head: 10) }
        if t < 7 { frame.angles[.blaze] = Angles(torso: -4, head: -1) }
        trial.receive(frame, at: Double(t))
    }
    let hold = trial.results[0]
    precondition(hold.coverage == [.lifted: 5, .apple: 2, .blaze: 3])
    let ref = hold.median!
    precondition(ref.angles.count == 2 && ref.angles[.apple] == nil)
    var current = reading(tilt: 20)
    current.angles[.blaze] = Angles(torso: -20, head: 14)
    let changes = Comparison(current, vs: ref).changes
    precondition(changes.count == 1 && changes[.blaze]?.torsoLabel == "Recline")
    precondition(changes[.blaze]?.headLabel == "Head forward")
}

func snapshotDecisions() {
    var policy = SnapshotPolicy()
    var neutral = reading()
    neutral.angles = [.blaze: Angles(torso: 0, head: 0)]
    precondition(policy.request(neutral, at: 0) == .none)
    precondition(policy.request(neutral, at: 15) == .none)
    precondition(policy.request(neutral, at: 30) == .calibrate)
    precondition(policy.record(Angles(torso: 15, head: -2), for: .calibrate) == nil)
    var leaned = neutral
    leaned.angles[.blaze] = Angles(torso: 9, head: 0)
    precondition(policy.request(leaned, at: 45) == .none) // cooldown
    precondition(policy.request(neutral, at: 90) == .none)
    precondition(policy.request(leaned, at: 105) == .verify)
    let delta = policy.record(Angles(torso: 22, head: -12), for: .verify)!
    precondition(abs(delta + 10 * .pi / 180) < 0.0001)
    precondition(policy.request(leaned, at: 120) == .none)
    precondition(policy.request(reading(), at: 165) == .none) // missing skeleton
    precondition(policy.request(leaned, at: 400) == .none) // stale reference
    precondition(policy.request(leaned, at: 415) == .none)
    precondition(policy.request(leaned, at: 430) == .calibrate)
    precondition(policy.request(leaned, at: 445) == .none) // failed calibration
}

@main struct BaselineChecks {
    static func main() throws {
        sameSkeletonDifferentDepth()
        depthIsAffineInvariant()
        missingEvidenceAndOutliers()
        croppedChest()
        guidedTrial()
        try testDepthRegions()
        try isolationBeforeInference()
        headVersusTorso()
        try liftedSkeleton()
        worldLandmarks()
        independentCoverage()
        borderlineCoverage()
        snapshotDecisions()
        print("Comparison checks passed.")
    }
}
