import CoreImage

enum LabMode: String, CaseIterable, Sendable {
    case compare = "All three"
    case pair = "RTMPose + BlazePose"
    case blaze = "BlazePose"
    case depth = "2D + depth"

    var methods: [Method] {
        switch self {
        case .compare: Method.allCases
        case .pair: [.lifted, .blaze]
        case .blaze: [.blaze]
        case .depth: []
        }
    }

    var guidedMode: LabMode { self == .pair ? .pair : .compare }
}

struct Analysis: Sendable {
    let image: CGImage
    let map: CGImage?
    let joints: [Landmark]
    let body: Body?
    let skeletons: [Method: Skeleton]
    let reading: Reading?
    let guidance: String
    let poseMS, depthMS: Int
    let times: [Method: Int]
    let light: Int
    let vision2D: Bool?
    let isolated: Bool

    var diagnostics: String {
        let scores = joints.map { String(format: "%.2f", $0.score) }.joined(separator: ",")
        let timings = Method.allCases.map { method in
            "\(method.rawValue) \(times[method] ?? 0) ms " + (skeletons[method] == nil ? "—" : "OK")
        }.joined(separator: " | ")
        return "Light \(light)% | Vision 2D \(vision2D.map(String.init) ?? "error") | RTM scores [\(scores)] | " +
            "Pose \(poseMS) ms | Depth \(depthMS) ms | \(timings) | \(guidance)"
    }
}

actor Analyzer {
    private var pipeline: PosePipeline?

    func analyze(_ source: CGImage, prior: SubjectAnchor? = nil, mode: LabMode = .compare) async throws -> Analysis {
        if pipeline == nil {
            guard let dir = Bundle.main.resourceURL else { throw LabError("Model directory missing.") }
            pipeline = try PosePipeline(directory: dir)
        }
        guard let pipeline else { throw LabError("Couldn’t load the models.") }
        let frame = try pipeline.detect(source, prior: prior, diagnostics: true)
        let image = frame.image, bounds = image.bounds, light = frame.light
        let joints = frame.joints
        guard let body = frame.body, let subject = frame.cutout else {
            let reading = frame.body.map { Reading(eyes: $0.eyes/bounds.width, shoulders: $0.shoulders/bounds.width, depth: nil) }
            return Analysis(image: image, map: nil, joints: joints, body: frame.body, skeletons: [:],
                            reading: reading, guidance: frame.hint, poseMS: frame.poseMS,
                            depthMS: 0, times: [:], light: light, vision2D: frame.vision2D, isolated: false)
        }
        async let appleResult = Self.applePose(subject.image, body: body, enabled: mode.methods.contains(.apple))
        let clock = ProcessInfo.processInfo
        let depthStart = clock.systemUptime
        let map = mode == .blaze ? nil : try? pipeline.depth(subject)
        let profile = map?.profile(body)
        let depthMS = Int((clock.systemUptime-depthStart)*1000)
        var skeletons: [Method: Skeleton] = [:]
        var times: [Method: Int] = [:]
        if mode.methods.contains(.lifted) {
            skeletons[.lifted] = map.flatMap { Skeleton.lift(body, joints: joints, map: $0) }
            times[.lifted] = Int((clock.systemUptime-depthStart)*1000)
        }
        if mode.methods.contains(.blaze) {
            let blazeStart = clock.systemUptime
            skeletons[.blaze] = pipeline.blaze(subject)
            times[.blaze] = Int((clock.systemUptime-blazeStart)*1000)
        }
        if let apple = await appleResult {
            skeletons[.apple] = apple.skeleton
            times[.apple] = apple.ms
        }
        let reading = Reading(eyes: body.eyes/bounds.width, shoulders: body.shoulders/bounds.width,
                              depth: profile?.torso, gap: profile?.gap, angles: skeletons.mapValues(\.angles))
        let message: String
        if mode == .blaze {
            message = skeletons[.blaze] == nil ? "Show both ears and shoulders for BlazePose." :
                "Subject isolated · BlazePose estimates the torso from inferred hips."
        } else if profile?.torso == nil && profile?.gap != nil {
            message = "Head depth only · Show more chest to estimate lean."
        } else if profile?.torso == nil {
            message = "Depth uncertain · Face forward and show both shoulders."
        } else {
            message = light < 30 ? "Subject isolated · Low light corrected" : "Subject isolated · Head, shoulders and chest in view"
        }
        return Analysis(image: image, map: try? map?.render(), joints: joints, body: body, skeletons: skeletons,
                        reading: reading, guidance: message, poseMS: frame.poseMS,
                        depthMS: depthMS, times: times, light: light,
                        vision2D: frame.vision2D, isolated: true)
    }

    private static func applePose(_ image: CGImage, body: Body, enabled: Bool) -> (skeleton: Skeleton?, ms: Int)? {
        guard enabled else { return nil }
        let clock = ProcessInfo.processInfo
        let start = clock.systemUptime
        let pose = Skeleton.estimate(image, body: body)
        return (pose, Int((clock.systemUptime-start)*1000))
    }
}
