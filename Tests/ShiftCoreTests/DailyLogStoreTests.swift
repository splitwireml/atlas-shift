import Foundation
import ShiftCore
import Testing

@Suite("DailyLogStore")
struct DailyLogStoreTests {
    private func makeTempStore() -> (DailyLogStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("shift-log-test-\(UUID().uuidString)", isDirectory: true)
        return (DailyLogStore(directoryURL: dir), dir)
    }

    @Test("Movement counts exclude camera pauses and leaving the frame")
    func movementSummary() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date()
        for resolution in [BoutResolution.moved, .markedDone, .paused, .away] {
            try store.recordBout(StillnessBout(startedAt: now.addingTimeInterval(-100), endedAt: now,
                                             durationSeconds: 100, wasNudged: false, resolution: resolution))
        }
        let week = try store.week(endingOn: now)
        #expect(week.days.map(\.shiftCount) == [0, 0, 0, 0, 0, 0, 2])
        #expect(week.summary.totalStillSeconds == 400)
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: now))
        #expect(try store.week(endingOn: tomorrow).days.last?.shiftCount == 0)
    }

    @Test("Records bouts, nudges, exports 7-day Atlas JSON, and deletes all logs")
    func recordExportAndDelete() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date()
        let bout = StillnessBout(
            startedAt: now.addingTimeInterval(-1800),
            endedAt: now,
            durationSeconds: 1800,
            wasNudged: true,
            resolution: .moved
        )
        try store.recordBout(bout)
        try store.recordNudge(at: now)
        try store.recordSnooze(at: now)

        let today = try store.todaySummary(now: now)
        #expect(today.bouts.count == 1)
        #expect(today.nudgeCount == 1)
        #expect(today.snoozeCount == 1)
        #expect(today.totalStillSeconds == 1800)

        let exportData = try store.exportWeek(endingOn: now)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(WeeklyAtlasExport.self, from: exportData)
        #expect(decoded.schemaVersion == 1)
        #expect(decoded.days.count == 7)
        #expect(decoded.summary.totalNudges == 1)
        #expect(decoded.summary.longestBoutSeconds == 1800)

        // Ensure JSON contains zero image/keypoint terms
        let rawText = String(decoding: exportData, as: UTF8.self)
        #expect(!rawText.contains("nose"))
        #expect(!rawText.contains("pixel"))

        try store.deleteAllLogs()
        let afterDelete = try store.todaySummary(now: now)
        #expect(afterDelete.bouts.isEmpty)
        #expect(afterDelete.nudgeCount == 0)
    }
}
