import Foundation
import ShiftCore
import Testing

@Suite("StillnessDetector")
struct StillnessDetectorTests {
    private let extractor = FeatureExtractor()

    private func feedNeutral(
        into detector: inout StillnessDetector,
        from start: TimeInterval,
        to end: TimeInterval,
        step: TimeInterval = 3.0
    ) -> [StillnessEvent] {
        var events: [StillnessEvent] = []
        var t = start
        while t <= end + 1e-6 {
            let pose = TestPoseFactory.neutralPose(at: t)
            events.append(contentsOf: detector.process(extractor.extract(from: pose), at: t))
            t += step
        }
        return events
    }

    @Test("Full lifecycle: settling -> still -> one nudge -> one reminder -> silence")
    func fullLifecycleAndSilence() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(
            thresholdSeconds: 1800,
            settlingDurationSeconds: 12,
            reminderDelaySeconds: 600
        ))

        let events = feedNeutral(into: &detector, from: 0, to: 5400, step: 3)

        let nudges = events.filter {
            if case .sendNudge = $0 { return true }
            return false
        }
        let reminders = events.filter {
            if case .sendReminder = $0 { return true }
            return false
        }

        #expect(nudges.count == 1)
        #expect(reminders.count == 1)
        if case .nudged(_, _, let reminderSent, _) = detector.state {
            #expect(reminderSent == true)
        } else {
            Issue.record("Expected nudged state after 90 minutes")
        }
    }

    @Test("Brief movement under 10s does not reset stillness")
    func briefMovementDoesNotReset() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(
            thresholdSeconds: 1800,
            settlingDurationSeconds: 6,
            movementSustainSeconds: 10
        ))

        _ = feedNeutral(into: &detector, from: 0, to: 600, step: 3)

        // Move far away for 6 seconds (t=603, 606)
        for t in [603.0, 606.0] {
            let shifted = TestPoseFactory.neutralPose(at: t, centerX: 0.85, headOffsetX: 0.25)
            _ = detector.process(extractor.extract(from: shifted), at: t)
        }

        // Return to neutral at t=609
        let returnEvents = detector.process(extractor.extract(from: TestPoseFactory.neutralPose(at: 609)), at: 609)
        let bouts = returnEvents.filter {
            if case .completedBout = $0 { return true }
            return false
        }
        #expect(bouts.isEmpty)

        if case .still(let elapsed, _, _) = detector.state {
            #expect(elapsed > 590)
        } else {
            Issue.record("Expected stillness to remain intact after brief 6s movement")
        }
    }

    @Test("Sustained movement >= 10s resets stillness and records bout")
    func sustainedMovementResets() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(
            thresholdSeconds: 1800,
            settlingDurationSeconds: 6,
            movementSustainSeconds: 10
        ))

        _ = feedNeutral(into: &detector, from: 0, to: 600, step: 3)

        var collectedEvents: [StillnessEvent] = []
        // Sustained big shift from t=603 through t=618 (15s > 10s)
        for t in stride(from: 603.0, through: 618.0, by: 3.0) {
            let shifted = TestPoseFactory.neutralPose(at: t, centerX: 0.82, headOffsetX: 0.25)
            collectedEvents.append(contentsOf: detector.process(extractor.extract(from: shifted), at: t))
        }

        let bouts = collectedEvents.compactMap { event -> StillnessBout? in
            if case .completedBout(let bout) = event { return bout }
            return nil
        }
        #expect(bouts.count == 1)
        #expect(bouts.first?.resolution == .moved)
        if case .settling = detector.state {
            // Expected
        } else {
            Issue.record("Expected settling state right after sustained movement reset")
        }
    }

    @Test("A sustained seat shift moves the head and shoulders together and counts once")
    func automaticSeatShift() throws {
        var detector = StillnessDetector(configuration: StillnessConfiguration(settings: .default))
        _ = feedNeutral(into: &detector, from: 0, to: 150, step: 15)
        // Translating 0.08 of the image is just over a quarter shoulder width.
        // Head relative to shoulders and shoulder tilt remain unchanged.
        var events = [StillnessEvent]()
        for t in stride(from: 165.0, through: 285, by: 15) {
            let pose = TestPoseFactory.neutralPose(at: t, centerX: 0.58)
            events += detector.process(extractor.extract(from: pose), at: t)
            if t == 165 { #expect(!events.contains { if case .completedBout = $0 { true } else { false } }) }
        }
        let bouts = events.compactMap { event -> StillnessBout? in
            if case .completedBout(let bout) = event { return bout }
            return nil
        }
        #expect(bouts.map(\.resolution) == [.moved])
        #expect(try #require(bouts.first).endedAt.timeIntervalSince1970 == 180)
        guard case .still(let elapsed, _, _) = detector.state else {
            Issue.record("Expected Shift to settle again automatically")
            return
        }
        #expect(elapsed == 90)
    }

    @Test("Small jitter and a one-frame shift cannot reset the timer")
    func ignoreSmallAndTransientShifts() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(settings: .default))
        _ = feedNeutral(into: &detector, from: 0, to: 150, step: 15)
        for (index, x) in [0.52, 0.48, 0.51, 0.59, 0.50, 0.52, 0.52].enumerated() {
            let t = 165.0 + Double(index) * 15
            let pose = TestPoseFactory.neutralPose(at: t, centerX: x)
            let events = detector.process(extractor.extract(from: pose), at: t)
            #expect(!events.contains { if case .completedBout = $0 { true } else { false } })
        }
    }

    @Test("A lost sample stream cannot confirm movement")
    func discontinuousMovement() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(settings: .default))
        _ = feedNeutral(into: &detector, from: 0, to: 150, step: 15)
        for t in [165.0, 300.0] {
            let pose = TestPoseFactory.neutralPose(at: t, centerX: 0.66)
            let events = detector.process(extractor.extract(from: pose), at: t)
            #expect(!events.contains { if case .completedBout = $0 { true } else { false } })
        }
    }

    @Test("Hold the nudge or reminder while movement is being confirmed")
    func movementAtAlertBoundary() {
        var config = StillnessConfiguration(settings: .default)
        config.thresholdSeconds = 60
        config.reminderDelaySeconds = 30
        for start in [75.0, 105.0] {
            var detector = StillnessDetector(configuration: config)
            _ = feedNeutral(into: &detector, from: 0, to: start - 15, step: 15)
            let pose = TestPoseFactory.neutralPose(at: start, centerX: 0.66)
            let pending = detector.process(extractor.extract(from: pose), at: start)
            #expect(!pending.contains { event in
                switch event {
                case .sendNudge, .sendReminder: true
                default: false
                }
            })
            // If the next check disproves the shift, the due alert still fires.
            let resumed = feedNeutral(into: &detector, from: start + 15, to: start + 15, step: 15)
            if start == 75 {
                #expect(resumed.contains { if case .sendNudge = $0 { true } else { false } })
            } else {
                #expect(resumed.contains { if case .sendReminder = $0 { true } else { false } })
            }
        }
    }

    @Test("Low visibility pauses accumulation without resetting progress")
    func lowVisibilityPreservesElapsed() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(
            thresholdSeconds: 1800,
            settlingDurationSeconds: 6
        ))

        _ = feedNeutral(into: &detector, from: 0, to: 300, step: 3)

        var obscured = TestPoseFactory.neutralPose(at: 303)
        obscured.leftShoulder = nil
        _ = detector.process(extractor.extract(from: obscured), at: 303)
        _ = detector.process(extractor.extract(from: obscured), at: 330)

        if case .lowVisibility(let preserved) = detector.state {
            #expect(preserved >= 290)
        } else {
            Issue.record("Expected lowVisibility state")
        }

        _ = detector.process(extractor.extract(from: TestPoseFactory.neutralPose(at: 333)), at: 333)
        if case .still(let elapsed, _, _) = detector.state {
            #expect(elapsed >= 290 && elapsed < 305)
        } else {
            Issue.record("Expected still state restored with preserved elapsed time")
        }
    }

    @Test("No person for >= 15s transitions to away and records bout")
    func awayAfterTimeout() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(
            thresholdSeconds: 1800,
            settlingDurationSeconds: 6,
            awayTimeoutSeconds: 15
        ))

        _ = feedNeutral(into: &detector, from: 0, to: 200, step: 3)

        var events: [StillnessEvent] = []
        for t in stride(from: 203.0, through: 221.0, by: 3.0) {
            events.append(contentsOf: detector.process(.noPerson, at: t))
        }

        #expect(detector.state == .away)
        let awayBouts = events.compactMap { e -> StillnessBout? in
            if case .completedBout(let b) = e { return b }
            return nil
        }
        #expect(awayBouts.count == 1)
        #expect(awayBouts.first?.resolution == .away)
    }

    @Test("Snooze delays reminder and markMoved resets with markedDone bout")
    func snoozeAndMarkMoved() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(
            thresholdSeconds: 300,
            settlingDurationSeconds: 6,
            reminderDelaySeconds: 600
        ))

        _ = feedNeutral(into: &detector, from: 0, to: 310, step: 3)
        if case .nudged = detector.state {
            // Expected
        } else {
            Issue.record("Expected nudged state")
        }

        // Snooze for 10 min at t=312 -> due at t=912
        _ = detector.snooze(for: 600, at: 312)
        let beforeDue = feedNeutral(into: &detector, from: 315, to: 909, step: 3)
        #expect(!beforeDue.contains { if case .sendReminder = $0 { return true }; return false })

        let atDue = feedNeutral(into: &detector, from: 912, to: 930, step: 3)
        let reminders = atDue.filter { if case .sendReminder = $0 { return true }; return false }
        #expect(reminders.count == 1)

        let doneEvents = detector.markMoved(at: 935)
        let doneBouts = doneEvents.compactMap { e -> StillnessBout? in
            if case .completedBout(let b) = e { return b }
            return nil
        }
        #expect(doneBouts.first?.resolution == .markedDone)
    }

    @Test("Pause halts accumulation and clock gap is clamped")
    func pauseAndClockClamp() {
        var detector = StillnessDetector(configuration: StillnessConfiguration(
            thresholdSeconds: 1800,
            settlingDurationSeconds: 6,
            maxSampleGapSeconds: 30
        ))
        _ = feedNeutral(into: &detector, from: 0, to: 100, step: 3)

        _ = detector.pause(reason: .screenLocked, at: 103)
        #expect(detector.state == .paused(.screenLocked))
        let ignored = detector.process(extractor.extract(from: TestPoseFactory.neutralPose(at: 1000)), at: 1000)
        #expect(ignored.isEmpty)

        // Short resume (<= 300s) preserves state; long resume (> 300s) resets
        _ = detector.resume(at: 500)
        if case .settling = detector.state {
            // Expected after > 5 min pause
        } else {
            Issue.record("Expected settling after long pause")
        }
    }

    @Test("Sensitivity preset adjusts tolerance band")
    func sensitivityPresets() {
        let gentle = StillnessConfiguration(sensitivity: .gentle)
        let balanced = StillnessConfiguration(sensitivity: .balanced)
        let sensitive = StillnessConfiguration(sensitivity: .sensitive)

        #expect(gentle.effectiveToleranceBands[0] > balanced.effectiveToleranceBands[0])
        #expect(balanced.effectiveToleranceBands[0] > sensitive.effectiveToleranceBands[0])
    }

    @Test("ShiftSettings decodes legacy JSON missing captureMode and defaults to momentary")
    func settingsBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "thresholdMinutes": 45,
          "sensitivity": "gentle",
          "samplingIntervalSeconds": 4.0,
          "quietHours": { "enabled": false, "startMinutesFromMidnight": 1320, "endMinutesFromMidnight": 480 },
          "pauseOnBattery": true,
          "launchAtLogin": false,
          "driftDetectionEnabled": false,
          "recordTracesEnabled": false
        }
        """
        let decoded = try JSONDecoder().decode(ShiftSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.thresholdMinutes == 45)
        #expect(decoded.captureMode == .momentary)
        #expect(decoded.snapshotIntervalSeconds == 15.0)
        #expect(decoded.activeSamplingIntervalSeconds == 15.0)
    }

    @Test("Momentary snapshot config settles in 2 snapshots, nudges at 30m, and resets on 2 consecutive shifts")
    func momentarySnapshotDetectorBehavior() {
        let settings = ShiftSettings(
            thresholdMinutes: 30,
            sensitivity: .balanced,
            captureMode: .momentary,
            snapshotIntervalSeconds: 15.0
        )
        var detector = StillnessDetector(configuration: StillnessConfiguration(settings: settings))

        // Settle in 2 snapshots (t=0, t=15)
        _ = detector.process(extractor.extract(from: TestPoseFactory.neutralPose(at: 0)), at: 0)
        _ = detector.process(extractor.extract(from: TestPoseFactory.neutralPose(at: 15)), at: 15)
        if case .still = detector.state {
            // Expected
        } else {
            Issue.record("Expected still state after 2 momentary snapshots")
        }

        // Single shifted snapshot does NOT reset
        let shifted1 = TestPoseFactory.neutralPose(at: 30, centerX: 0.85, headOffsetX: 0.25)
        let singleShiftEvents = detector.process(extractor.extract(from: shifted1), at: 30)
        #expect(!singleShiftEvents.contains { if case .completedBout = $0 { return true }; return false })

        // Return to neutral and sit through 30 minutes of 15s snapshots
        let events = feedNeutral(into: &detector, from: 45, to: 1860, step: 15)
        let nudges = events.filter { if case .sendNudge = $0 { return true }; return false }
        #expect(nudges.count == 1)

        // Two consecutive shifted snapshots DO reset stillness
        let shifted2 = TestPoseFactory.neutralPose(at: 1875, centerX: 0.85, headOffsetX: 0.25)
        let shifted3 = TestPoseFactory.neutralPose(at: 1890, centerX: 0.85, headOffsetX: 0.25)
        _ = detector.process(extractor.extract(from: shifted2), at: 1875)
        let resetEvents = detector.process(extractor.extract(from: shifted3), at: 1890)
        let movedBouts = resetEvents.compactMap { e -> StillnessBout? in
            if case .completedBout(let b) = e { return b }
            return nil
        }
        #expect(movedBouts.count == 1)
        #expect(movedBouts.first?.resolution == .moved)
    }
}
