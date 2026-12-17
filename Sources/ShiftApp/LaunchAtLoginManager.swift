import Foundation
import ServiceManagement

@MainActor
public final class LaunchAtLoginManager {
    public private(set) var lastStatusMessage: String?

    public init() {}

    public var isEnabled: Bool {
        guard NotificationManager.isAvailableInCurrentProcess else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Bool {
        guard NotificationManager.isAvailableInCurrentProcess else {
            lastStatusMessage = "Launch at login requires running Atlas - Shift.app."
            return false
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            lastStatusMessage = nil
            return true
        } catch {
            lastStatusMessage = error.localizedDescription
            return false
        }
    }
}
