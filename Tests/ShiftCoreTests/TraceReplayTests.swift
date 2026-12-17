import Foundation
import ShiftCore
import Testing

@Suite("TraceReplay")
struct TraceReplayTests {
    @Test("JSONL writer/reader round-trip preserves recorded numerical samples")
    func traceRoundTrip() throws {
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("shift-trace-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let writer = try TraceWriter(fileURL: tempFile)
        for i in 0..<5 {
            let t = Double(i) * 3.0
            let sample = RecordedSample(
                timestamp: t,
                pose: TestPoseFactory.neutralPose(at: t),
                label: "neutral"
            )
            try writer.append(sample)
        }

        let loaded = try TraceReader.read(from: tempFile)
        #expect(loaded.count == 5)
        #expect(loaded.first?.label == "neutral")
        #expect(loaded.last?.timestamp == 12.0)
    }

    @Test("Replaying synthetic 30-min stillness trace emits exactly one nudge")
    func replayStillnessTrace() {
        var samples: [RecordedSample] = []
        for t in stride(from: 0.0, through: 1900.0, by: 3.0) {
            samples.append(RecordedSample(timestamp: t, pose: TestPoseFactory.neutralPose(at: t)))
        }

        let result = TracePlayer.replay(
            samples: samples,
            stillnessConfig: StillnessConfiguration(thresholdSeconds: 1800, settlingDurationSeconds: 12)
        )

        #expect(result.validCount == samples.count)
        let nudges = result.stillnessEvents.filter {
            if case .sendNudge = $0 { return true }
            return false
        }
        #expect(nudges.count == 1)
    }

    @Test("RecordedTracePoseSource streams samples sequentially")
    func tracePoseSource() async throws {
        let samples = (0..<3).map { i in
            RecordedSample(timestamp: Double(i) * 3.0, pose: TestPoseFactory.neutralPose(at: Double(i) * 3.0))
        }
        let source = RecordedTracePoseSource(samples: samples)
        var count = 0
        while try await source.nextSample() != nil {
            count += 1
        }
        #expect(count == 3)
    }
}
