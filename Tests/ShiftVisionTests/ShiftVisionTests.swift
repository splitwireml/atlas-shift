import CoreVideo
import Foundation
import ShiftCore
import ShiftVision
import Testing

@Suite("ShiftVision")
struct ShiftVisionTests {
    private func makeBlankPixelBuffer(width: Int = 640, height: Int = 480) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess else { return nil }
        return pixelBuffer
    }

    @Test("VisionPoseAnalyzer runs single-pass 2D pose + face on blank buffer without throwing")
    func blankBufferVisionPass() async throws {
        guard let buffer = makeBlankPixelBuffer() else {
            Issue.record("Failed to allocate test CVPixelBuffer")
            return
        }

        let analyzer = VisionPoseAnalyzer()
        let sample = try await analyzer.analyze(pixelBuffer: buffer, timestamp: 100.0, include3D: false)
        #expect((sample.poseLatencyMs ?? 0) > 0)

        let extraction = FeatureExtractor().extract(from: sample)
        #expect(extraction == .noPerson)
    }

    @Test("CameraBusyMonitor queries CoreMediaIO devices cleanly")
    func cameraBusyMonitorQuery() {
        let devices = CameraBusyMonitor.queryRunningCameraDevices()
        // Devices may be empty in headless VMs or populated on Macs; ensure no crash and valid IDs.
        for dev in devices {
            #expect(dev.deviceID != 0)
        }
        _ = CameraBusyMonitor.isOtherAppUsingCamera(shiftSessionActive: false, activeCameraUID: nil)
    }

    @Test("QuietHours handles overnight and daytime spans accurately")
    func quietHoursEdgeCases() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let overnight = QuietHours(
            enabled: true,
            startMinutesFromMidnight: 22 * 60,
            endMinutesFromMidnight: 8 * 60
        )

        let lateNight = Date(timeIntervalSince1970: 23 * 3600) // 23:00 UTC
        let earlyMorning = Date(timeIntervalSince1970: 7 * 3600) // 07:00 UTC
        let midday = Date(timeIntervalSince1970: 12 * 3600) // 12:00 UTC

        #expect(overnight.isActive(at: lateNight, calendar: calendar) == true)
        #expect(overnight.isActive(at: earlyMorning, calendar: calendar) == true)
        #expect(overnight.isActive(at: midday, calendar: calendar) == false)

        let daytime = QuietHours(
            enabled: true,
            startMinutesFromMidnight: 13 * 60,
            endMinutesFromMidnight: 14 * 60
        )
        let oneThirty = Date(timeIntervalSince1970: 13 * 3600 + 30 * 60)
        #expect(daytime.isActive(at: oneThirty, calendar: calendar) == true)
        #expect(daytime.isActive(at: midday, calendar: calendar) == false)
    }
}
