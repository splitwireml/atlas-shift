import AppKit
import SwiftUI

@main
struct LabEntry {
    @MainActor static func main() async {
        let options = CommandLine.arguments
        do {
            if options.contains("--smoke-test") {
                let example = try CGImage.read(sampleURL)
                let analyzer = Analyzer()
                let result = try await analyzer.analyze(example)
                print(result.diagnostics)
                guard result.reading?.depth != nil, result.reading?.gap != nil else {
                    throw LabError("Example analysis failed.")
                }
                for method in Method.allCases {
                    guard let skeleton = result.skeletons[method] else {
                        throw LabError("No sample skeleton for \(method.rawValue).")
                    }
                    print(method.rawValue, String(format: "Torso %.1f°, head relative to torso %.1f°", skeleton.tilt, skeleton.headAngle))
                }
                // Two different-sized people. Keep only the central subject.
                guard let scene = CGContext(data: nil, width: 1024, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { throw LabError("Couldn’t build the two-person test frame.") }
                scene.draw(example, in: CGRect(x: 230, y: 0, width: 512, height: 512))
                scene.draw(example, in: CGRect(x: 765, y: 120, width: 250, height: 250))
                guard let pair = scene.makeImage() else { throw LabError("Couldn’t make the test frame.") }
                let two = try await analyzer.analyze(pair)
                print("Two people", two.diagnostics)
                guard two.skeletons.count == Method.allCases.count,
                      let selected = two.body, (390...530).contains(selected.nose.x),
                      selected.subjectCrop.maxX < 765, let map = two.map,
                      let bytes = map.dataProvider?.data, let rgb = CFDataGetBytePtr(bytes) else {
                    throw LabError("Expected the central subject in the two-person image.")
                }
                for y in 0..<map.height {
                    // The rightmost strip is beyond the allowed subject region.
                    for x in (map.width*9/10)..<map.width {
                        let i = y*map.bytesPerRow+x*4
                        guard rgb[i] == 17 && rgb[i+1] == 19 && rgb[i+2] == 22 else {
                            throw LabError("Unexpected depth outside the selected subject.")
                        }
                    }
                }
                let openPair = try await analyzer.analyze(example, mode: LabMode.pair.guidedMode)
                guard Set(openPair.times.keys) == [.lifted, .blaze],
                      Set(openPair.skeletons.keys) == [.lifted, .blaze], openPair.map != nil else {
                    throw LabError("The paired comparison should only run RTMPose + depth and BlazePose.")
                }
                print("Paired comparison", openPair.diagnostics)
                let lean = try await analyzer.analyze(example, mode: .depth)
                guard lean.map != nil, lean.skeletons.isEmpty, lean.reading?.angles.isEmpty == true, lean.times.isEmpty else {
                    throw LabError("Lightweight mode did not skip 3D.")
                }
                print("3D disabled", lean.diagnostics)
                let direct = try await analyzer.analyze(example, mode: .blaze)
                guard direct.isolated, direct.map == nil, direct.reading?.gap == nil,
                      direct.times.count == 1, direct.skeletons[.blaze] != nil else {
                    throw LabError("BlazePose preview must skip depth and Apple 3D.")
                }
                print("BlazePose preview", direct.diagnostics)
                guard let blank = CGContext(data: nil, width: 480, height: 270, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage(),
                      case let empty = try await analyzer.analyze(blank),
                      empty.reading == nil, empty.map == nil, empty.skeletons.isEmpty else {
                    throw LabError("Blank image check failed.")
                }
                print("Image checks passed.")
            } else if options.contains("--benchmark") {
                let analyzer = Analyzer()
                let sample = try CGImage.read(sampleURL)
                _ = try await analyzer.analyze(sample)
                var runs: [Analysis] = []
                var totals: [Double] = []
                for _ in 0..<7 {
                    let start = ProcessInfo.processInfo.systemUptime
                    runs.append(try await analyzer.analyze(sample))
                    totals.append((ProcessInfo.processInfo.systemUptime-start)*1000)
                }
                print("Warm sample medians in ms. Shared preprocessing excluded from individual methods.")
                for method in Method.allCases {
                    let times = runs.compactMap { $0.times[method].map(Double.init) }
                    let usable = runs.filter { $0.skeletons[method] != nil }.count
                    print(method.rawValue, times.median ?? .nan, "ms,", usable, "of", runs.count, "usable")
                }
                print("Shared RTMPose", runs.map { Double($0.poseMS) }.median ?? .nan, "ms")
                print("Full analysis", Int(totals.median ?? 0), "ms")
                var direct: [Double] = []
                for _ in 0..<7 {
                    let start = ProcessInfo.processInfo.systemUptime
                    let frame = try await analyzer.analyze(sample, mode: .blaze)
                    guard frame.skeletons[.blaze] != nil else { throw LabError("No BlazePose result.") }
                    direct.append((ProcessInfo.processInfo.systemUptime-start)*1000)
                }
                print("BlazePose with shared preprocessing", Int(direct.median ?? 0), "ms")
                try await checkScaleSensitivity(analyzer, sample: sample)
            } else if options.contains("--camera-check") {
                let camera = LabCamera()
                let engine = Analyzer()
                _ = try await engine.analyze(CGImage.read(sampleURL))
                defer { camera.stop() }
                var readings: [Reading] = []
                var anchor: SubjectAnchor?
                var apple = 0, failures = 0, total = 0
                for try await image in try await camera.frames() {
                    let result = try await engine.analyze(image, prior: anchor)
                    if let body = result.body, result.isolated { anchor = SubjectAnchor(body) }
                    total += 1
                    print(result.diagnostics)
                    if let reading = result.reading { readings.append(reading) }
                    if result.vision2D == true { apple += 1 }
                    if result.vision2D == nil { failures += 1 }
                    if total == 10 { break }
                }
                print("Frames \(total) • Vision shoulders + nose \(apple) (errors \(failures)) • RTM usable \(readings.count) • head depth \(readings.compactMap(\.gap).count) • torso depth \(readings.compactMap(\.depth).count)")
                for method in Method.allCases {
                    print(method.rawValue, readings.compactMap { $0.angles[method] }.count, "of", total)
                }
                if let ref = Reading.reference(readings) {
                    for reading in readings {
                        let c = Comparison(reading, vs: ref)
                        print(String(format: "Eye %+.2f • shoulder %+.2f • head gap %+.2f • head depth %+.2f • shoulder depth %+.2f",
                                     c.eyeChange, c.shoulderChange, c.gapDelta ?? .nan, c.headDelta ?? .nan, c.shoulderDelta ?? .nan))
                    }
                }
            } else {
                NSApplication.shared.setActivationPolicy(.regular)
                LabApp.main()
            }
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }
}

// Rescale identical pixels inside a fixed laptop-sized frame. This is a
// sensitivity check with no actual rotation, not a simulated 3D chair slide.
private func checkScaleSensitivity(_ analyzer: Analyzer, sample: CGImage) async throws {
    let bounds = CGRect(x: 0, y: 0, width: 1280, height: 720)
    var baseline: Reading?
    for size in [900.0, 810.0, 720.0] {
        guard let ctx = CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw LabError("Cannot create scale test.") }
        ctx.setFillColor(gray: 0.47, alpha: 1)
        ctx.fill(bounds)
        ctx.draw(sample, in: CGRect(x: bounds.midX-size*0.44, y: bounds.height-size, width: size, height: size))
        guard let image = ctx.makeImage() else { throw LabError("Cannot render scale test.") }
        let result = try await analyzer.analyze(image)
        print("Scale", Int(size/9), "%", result.diagnostics)
        guard let reading = result.reading else {
            if baseline == nil { throw LabError("No usable scale reference.") }
            continue
        }
        if let baseline {
            let changes = Comparison(reading, vs: baseline).changes
            for method in Method.allCases {
                if let d = changes[method] {
                    print(method.rawValue, String(format: "Torso Δ %+.1f°, head Δ %+.1f°", d.torso, d.head))
                }
            }
        } else { baseline = reading }
    }
}

let sampleURL = Bundle.main.url(forResource: "astronaut", withExtension: "png") ?? URL(fileURLWithPath: "astronaut.png")

struct LabApp: App {
    private let session = LabSession()

    var body: some Scene {
        Window("Shift Lab", id: "lab") {
            Dashboard(session: session)
        }
        .defaultSize(width: 1070, height: 735)
        .windowResizability(.contentMinSize)
    }
}
