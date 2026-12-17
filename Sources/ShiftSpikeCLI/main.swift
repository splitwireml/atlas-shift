import AVFoundation
import Darwin
import Foundation
import ShiftCore
import ShiftVision

func printUsage() {
    print("""
    shift-spike — Shift M0 capture, Vision pose benchmark, and trace replay CLI

    USAGE:
      shift-spike --list-cameras
      shift-spike --check-camera-busy
      shift-spike --benchmark [--duration <sec>] [--interval <sec>] [--with-3d] [--camera <id>]
      shift-spike --record <output.jsonl> [--duration <sec>] [--interval <sec>] [--label <tag>] [--camera <id>]
      shift-spike --replay <input.jsonl> [--threshold-min <minutes>] [--drift]
      shift-spike --help
    """)
}

func argumentValue(for flag: String, in args: [String]) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

func currentResidentMemoryMB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return Double(info.resident_size) / (1024.0 * 1024.0)
}

func currentProcessCPUTimeSeconds() -> Double {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
    let sys = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0
    return user + sys
}

func percentile(_ sorted: [Double], p: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let idx = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * p)))
    return sorted[idx]
}

func stddev(_ values: [Double]) -> Double {
    guard values.count > 1 else { return 0 }
    let mean = values.reduce(0, +) / Double(values.count)
    let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)
    return sqrt(variance)
}

final class SampleCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [BodyPoseSample] = []

    func append(_ sample: BodyPoseSample) {
        lock.lock()
        samples.append(sample)
        lock.unlock()
    }

    func snapshot() -> [BodyPoseSample] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
}

let args = Array(CommandLine.arguments.dropFirst())

if args.isEmpty || args.contains("--help") || args.contains("-h") {
    printUsage()
    exit(0)
}

if args.contains("--list-cameras") {
    let cameras = CameraDiscovery.availableCameras()
    if cameras.isEmpty {
        print("No cameras found.")
    } else {
        for cam in cameras {
            let kind = cam.isExternal ? "external" : "built-in"
            print("- \(cam.name) [\(kind)] id=\(cam.id)")
        }
    }
    exit(0)
}

if args.contains("--check-camera-busy") {
    let states = CameraBusyMonitor.queryRunningCameraDevices()
    if states.isEmpty {
        print("No CoreMediaIO video input devices found.")
    } else {
        for dev in states {
            let uid = dev.uid ?? "unknown"
            print("deviceID=\(dev.deviceID) uid=\(uid) isRunningSomewhere=\(dev.isRunningSomewhere)")
        }
    }
    exit(0)
}

if let replayPath = argumentValue(for: "--replay", in: args) {
    let url = URL(fileURLWithPath: replayPath)
    do {
        let samples = try TraceReader.read(from: url)
        let thresholdMin = Double(argumentValue(for: "--threshold-min", in: args) ?? "30") ?? 30
        let enableDrift = args.contains("--drift")

        let result = TracePlayer.replay(
            samples: samples,
            stillnessConfig: StillnessConfiguration(thresholdSeconds: thresholdMin * 60),
            driftConfig: DriftConfiguration(enabled: enableDrift)
        )

        print("Replayed \(result.sampleCount) samples (valid=\(result.validCount), lowVis=\(result.lowVisibilityCount), noPerson=\(result.noPersonCount))")
        for event in result.stillnessEvents {
            print("[Stillness] \(event)")
        }
        if enableDrift {
            for event in result.driftEvents {
                print("[Drift] \(event)")
            }
        }
        print("Final stillness state: \(result.finalStillnessState)")
        if enableDrift {
            print("Final drift state: \(result.finalDriftState)")
        }
    } catch {
        fputs("Replay failed: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
    exit(0)
}

let isBenchmark = args.contains("--benchmark")
let recordPath = argumentValue(for: "--record", in: args)

if isBenchmark || recordPath != nil {
    let duration = Double(argumentValue(for: "--duration", in: args) ?? "15") ?? 15
    let interval = Double(argumentValue(for: "--interval", in: args) ?? "3") ?? 3
    let with3D = args.contains("--with-3d")
    let cameraID = argumentValue(for: "--camera", in: args)
    let label = argumentValue(for: "--label", in: args)

    let authorized = await CameraCaptureActor.requestAccess()
    guard authorized else {
        fputs("Camera access denied. Grant camera permission in System Settings > Privacy & Security > Camera.\n", stderr)
        exit(1)
    }

    let traceWriter: TraceWriter? = try recordPath.map {
        try TraceWriter(fileURL: URL(fileURLWithPath: $0))
    }

    let capture = CameraCaptureActor()
    let collector = SampleCollector()

    await capture.setHandlers(
        onSample: { sample in
            collector.append(sample)
            if let traceWriter {
                try? traceWriter.append(RecordedSample(timestamp: sample.timestamp, pose: sample, label: label))
            }
        },
        onEvent: { event in
            if case .failed(let msg) = event {
                fputs("Capture error: \(msg)\n", stderr)
            }
        }
    )

    let startWall = ProcessInfo.processInfo.systemUptime
    let startCPU = currentProcessCPUTimeSeconds()

    await capture.start(
        cameraID: cameraID,
        intervalSeconds: interval,
        previewEnabled: false,
        include3D: with3D
    )

    try await Task.sleep(for: .seconds(duration))
    await capture.stop()

    let elapsedWall = max(0.001, ProcessInfo.processInfo.systemUptime - startWall)
    let cpuSeconds = max(0, currentProcessCPUTimeSeconds() - startCPU)
    let avgCPUPercent = (cpuSeconds / elapsedWall) * 100.0
    let memMB = currentResidentMemoryMB()

    let samples = collector.snapshot()
    let extractor = FeatureExtractor()
    var validFrames: [FeatureFrame] = []
    for sample in samples {
        if case .valid(let frame) = extractor.extract(from: sample) {
            validFrames.append(frame)
        }
    }

    let latencies = samples.compactMap(\.poseLatencyMs).sorted()
    print(String(format: "Samples: %d (valid features: %d)", samples.count, validFrames.count))
    if !latencies.isEmpty {
        print(String(
            format: "Vision latency (ms): min=%.1f p50=%.1f p95=%.1f max=%.1f",
            latencies.first ?? 0,
            percentile(latencies, p: 0.50),
            percentile(latencies, p: 0.95),
            latencies.last ?? 0
        ))
    }
    print(String(format: "Process CPU: %.2f%% | Resident Memory: %.1f MB", avgCPUPercent, memMB))

    if validFrames.count > 1 {
        print(String(
            format: "Jitter stddev -> headRelX=%.4f headRelY=%.4f shoulderTilt=%.4f",
            stddev(validFrames.map(\.headRelX)),
            stddev(validFrames.map(\.headRelY)),
            stddev(validFrames.map(\.shoulderTilt))
        ))
    }
    if let recordPath {
        print("Saved \(samples.count) numerical trace samples to \(recordPath)")
    }
    exit(0)
}

printUsage()
exit(1)
