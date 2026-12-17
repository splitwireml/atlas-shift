import Foundation

/// How an active stillness bout ended.
public enum BoutResolution: String, Codable, Equatable, Sendable {
    case moved
    case markedDone
    case away
    case paused
}

/// Summary of one completed stillness period. Contains timestamps and durations only.
public struct StillnessBout: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var startedAt: Date
    public var endedAt: Date
    public var durationSeconds: TimeInterval
    public var wasNudged: Bool
    public var resolution: BoutResolution

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        endedAt: Date,
        durationSeconds: TimeInterval,
        wasNudged: Bool,
        resolution: BoutResolution
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = max(0, durationSeconds)
        self.wasNudged = wasNudged
        self.resolution = resolution
    }
}

/// One calendar day's log of stillness bouts and nudge counts. Zero images or keypoints.
public struct DailyLog: Codable, Equatable, Sendable {
    public var dateString: String
    public var bouts: [StillnessBout]
    public var nudgeCount: Int
    public var snoozeCount: Int

    public init(
        dateString: String,
        bouts: [StillnessBout] = [],
        nudgeCount: Int = 0,
        snoozeCount: Int = 0
    ) {
        self.dateString = dateString
        self.bouts = bouts
        self.nudgeCount = nudgeCount
        self.snoozeCount = snoozeCount
    }

    /// A pause or the user leaving the frame doesn't establish movement.
    public var shiftCount: Int {
        bouts.count { $0.resolution == .moved || $0.resolution == .markedDone }
    }

    public var totalStillSeconds: TimeInterval {
        bouts.reduce(0) { $0 + $1.durationSeconds }
    }

    public var longestBoutSeconds: TimeInterval {
        bouts.map(\.durationSeconds).max() ?? 0
    }
}

public struct WeeklySummary: Codable, Equatable, Sendable {
    public var totalStillSeconds: TimeInterval
    public var totalNudges: Int
    public var totalSnoozes: Int
    public var longestBoutSeconds: TimeInterval
    public var activeDays: Int

    public init(
        totalStillSeconds: TimeInterval,
        totalNudges: Int,
        totalSnoozes: Int,
        longestBoutSeconds: TimeInterval,
        activeDays: Int
    ) {
        self.totalStillSeconds = totalStillSeconds
        self.totalNudges = totalNudges
        self.totalSnoozes = totalSnoozes
        self.longestBoutSeconds = longestBoutSeconds
        self.activeDays = activeDays
    }
}

/// JSON export format for Atlas ("Export my week").
public struct WeeklyAtlasExport: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var rangeStart: String
    public var rangeEnd: String
    public var days: [DailyLog]
    public var summary: WeeklySummary

    public init(
        schemaVersion: Int = 1,
        exportedAt: Date,
        rangeStart: String,
        rangeEnd: String,
        days: [DailyLog],
        summary: WeeklySummary
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.rangeStart = rangeStart
        self.rangeEnd = rangeEnd
        self.days = days
        self.summary = summary
    }
}

/// Persists per-day JSON files (`YYYY-MM-DD.json`) containing only timestamps and durations.
public final class DailyLogStore: Sendable {
    public let directoryURL: URL
    private let lock = NSLock()

    public init(directoryURL: URL = DailyLogStore.defaultDirectoryURL()) {
        self.directoryURL = directoryURL
    }

    public static func defaultDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Shift", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
    }

    public func recordBout(_ bout: StillnessBout) throws {
        guard bout.durationSeconds > 0 else { return }
        try withLock {
            let key = Self.dateString(for: bout.endedAt)
            var log = try loadDayUnlocked(dateString: key) ?? DailyLog(dateString: key)
            log.bouts.append(bout)
            try saveDayUnlocked(log)
        }
    }

    public func recordNudge(at date: Date = Date()) throws {
        try withLock {
            let key = Self.dateString(for: date)
            var log = try loadDayUnlocked(dateString: key) ?? DailyLog(dateString: key)
            log.nudgeCount += 1
            try saveDayUnlocked(log)
        }
    }

    public func recordSnooze(at date: Date = Date()) throws {
        try withLock {
            let key = Self.dateString(for: date)
            var log = try loadDayUnlocked(dateString: key) ?? DailyLog(dateString: key)
            log.snoozeCount += 1
            try saveDayUnlocked(log)
        }
    }

    public func loadDay(for date: Date = Date()) throws -> DailyLog {
        let key = Self.dateString(for: date)
        return try withLock {
            try loadDayUnlocked(dateString: key) ?? DailyLog(dateString: key)
        }
    }

    public func todaySummary(now: Date = Date()) throws -> DailyLog {
        try loadDay(for: now)
    }

    public func week(endingOn endDate: Date = Date(), calendar: Calendar = .current) throws -> WeeklyAtlasExport {
        try withLock {
            var days: [DailyLog] = []
            for offset in stride(from: 6, through: 0, by: -1) {
                if let dayDate = calendar.date(byAdding: .day, value: -offset, to: endDate) {
                    let key = Self.dateString(for: dayDate)
                    let log = try loadDayUnlocked(dateString: key) ?? DailyLog(dateString: key)
                    days.append(log)
                }
            }
            let totalStill = days.reduce(0.0) { $0 + $1.totalStillSeconds }
            let totalNudges = days.reduce(0) { $0 + $1.nudgeCount }
            let totalSnoozes = days.reduce(0) { $0 + $1.snoozeCount }
            let longest = days.map(\.longestBoutSeconds).max() ?? 0
            let activeDays = days.filter { !$0.bouts.isEmpty || $0.nudgeCount > 0 }.count

            return WeeklyAtlasExport(
                exportedAt: endDate,
                rangeStart: days.first?.dateString ?? Self.dateString(for: endDate),
                rangeEnd: days.last?.dateString ?? Self.dateString(for: endDate),
                days: days,
                summary: WeeklySummary(
                    totalStillSeconds: totalStill,
                    totalNudges: totalNudges,
                    totalSnoozes: totalSnoozes,
                    longestBoutSeconds: longest,
                    activeDays: activeDays
                )
            )
        }
    }

    public func exportWeek(endingOn endDate: Date = Date(), calendar: Calendar = .current) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(week(endingOn: endDate, calendar: calendar))
    }

    public func deleteAllLogs() throws {
        try withLock {
            let fm = FileManager.default
            guard fm.fileExists(atPath: directoryURL.path) else { return }
            let contents = try fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil)
            for item in contents where item.pathExtension == "json" {
                try fm.removeItem(at: item)
            }
        }
    }

    public static func dateString(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func fileURL(for dateString: String) -> URL {
        directoryURL.appendingPathComponent("\(dateString).json", isDirectory: false)
    }

    private func loadDayUnlocked(dateString: String) throws -> DailyLog? {
        let url = fileURL(for: dateString)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DailyLog.self, from: data)
    }

    private func saveDayUnlocked(_ log: DailyLog) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(log)
        try data.write(to: fileURL(for: log.dateString), options: [.atomic])
    }
}
