import Foundation

/// A numbers-only recorded sample for offline trace replay and detector evaluation.
public struct RecordedSample: Codable, Equatable, Sendable {
    public var timestamp: TimeInterval
    public var pose: BodyPoseSample
    public var label: String?

    public init(timestamp: TimeInterval, pose: BodyPoseSample, label: String? = nil) {
        self.timestamp = timestamp
        self.pose = pose
        self.label = label
    }
}

/// Appends JSONL `RecordedSample` records to disk (numbers only, zero pixel data).
public final class TraceWriter: @unchecked Sendable {
    public let fileURL: URL
    private let handle: FileHandle
    private let encoder = JSONEncoder()
    private let lock = NSLock()

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        }
        self.handle = try FileHandle(forWritingTo: fileURL)
        try self.handle.seekToEnd()
    }

    deinit {
        try? handle.close()
    }

    public func append(_ sample: RecordedSample) throws {
        lock.lock()
        defer { lock.unlock() }
        var data = try encoder.encode(sample)
        data.append(0x0A) // newline
        try handle.write(contentsOf: data)
    }
}

/// Reads JSONL `RecordedSample` files back into memory.
public enum TraceReader {
    public static func read(from fileURL: URL) throws -> [RecordedSample] {
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        return try parse(jsonl: content)
    }

    public static func parse(jsonl: String) throws -> [RecordedSample] {
        let decoder = JSONDecoder()
        var samples: [RecordedSample] = []
        for rawLine in jsonl.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { continue }
            samples.append(try decoder.decode(RecordedSample.self, from: data))
        }
        return samples
    }
}

/// Output summary produced by replaying a recorded trace through `ShiftCore` detectors.
public struct TraceReplayResult: Equatable, Sendable {
    public var sampleCount: Int
    public var validCount: Int
    public var lowVisibilityCount: Int
    public var noPersonCount: Int
    public var stillnessEvents: [StillnessEvent]
    public var driftEvents: [DriftEvent]
    public var finalStillnessState: StillnessState
    public var finalDriftState: DriftState

    public init(
        sampleCount: Int,
        validCount: Int,
        lowVisibilityCount: Int,
        noPersonCount: Int,
        stillnessEvents: [StillnessEvent],
        driftEvents: [DriftEvent],
        finalStillnessState: StillnessState,
        finalDriftState: DriftState
    ) {
        self.sampleCount = sampleCount
        self.validCount = validCount
        self.lowVisibilityCount = lowVisibilityCount
        self.noPersonCount = noPersonCount
        self.stillnessEvents = stillnessEvents
        self.driftEvents = driftEvents
        self.finalStillnessState = finalStillnessState
        self.finalDriftState = finalDriftState
    }
}

/// Deterministic offline replay engine for unit tests and M0/Phase 2 evaluation.
public enum TracePlayer {
    public static func replay(
        samples: [RecordedSample],
        extractor: FeatureExtractor = FeatureExtractor(),
        stillnessConfig: StillnessConfiguration = StillnessConfiguration(),
        driftConfig: DriftConfiguration = DriftConfiguration(enabled: false)
    ) -> TraceReplayResult {
        var stillness = StillnessDetector(configuration: stillnessConfig)
        var drift = DriftDetector(configuration: driftConfig)

        var validCount = 0
        var lowVisCount = 0
        var noPersonCount = 0
        var stillnessEvents: [StillnessEvent] = []
        var driftEvents: [DriftEvent] = []

        for sample in samples {
            let extraction = extractor.extract(from: sample.pose)
            switch extraction {
            case .valid: validCount += 1
            case .lowVisibility: lowVisCount += 1
            case .noPerson: noPersonCount += 1
            }

            stillnessEvents.append(contentsOf: stillness.process(extraction, at: sample.timestamp))
            if driftConfig.enabled {
                driftEvents.append(contentsOf: drift.process(extraction, at: sample.timestamp))
            }
        }

        return TraceReplayResult(
            sampleCount: samples.count,
            validCount: validCount,
            lowVisibilityCount: lowVisCount,
            noPersonCount: noPersonCount,
            stillnessEvents: stillnessEvents,
            driftEvents: driftEvents,
            finalStillnessState: stillness.state,
            finalDriftState: drift.state
        )
    }
}

/// `PoseSource` implementation backed by recorded numerical samples.
public actor RecordedTracePoseSource: PoseSource {
    private let samples: [RecordedSample]
    private var cursor: Int = 0

    public init(samples: [RecordedSample]) {
        self.samples = samples
    }

    public func nextSample() async throws -> BodyPoseSample? {
        guard cursor < samples.count else { return nil }
        let sample = samples[cursor].pose
        cursor += 1
        return sample
    }
}
