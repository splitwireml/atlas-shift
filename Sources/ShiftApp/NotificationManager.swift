import Foundation
import UserNotifications

public enum NotificationActionResult: Sendable {
    case stillnessDone
    case stillnessSnooze10Min
    case driftThisIsFine
    case driftWrong
}

/// Manages macOS `UNUserNotificationCenter` nudges and action buttons.
/// Safely no-ops when launched as a bare binary outside a `.app` bundle.
@MainActor
public final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    private enum IDs {
        static let nudge = "shift.nudge"
        static let reminder = "shift.reminder"
        static let stillnessCategory = "SHIFT_STILLNESS_NUDGE"
        static let driftCategory = "SHIFT_DRIFT_NUDGE"
        static let actionDone = "ACTION_DONE"
        static let actionSnooze10 = "ACTION_SNOOZE_10"
        static let actionDriftFine = "ACTION_DRIFT_FINE"
        static let actionDriftWrong = "ACTION_DRIFT_WRONG"
    }

    public var onAction: (@MainActor (NotificationActionResult) -> Void)?
    private var center: UNUserNotificationCenter?

    public static var isAvailableInCurrentProcess: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    public func configure() {
        guard Self.isAvailableInCurrentProcess else {
            center = nil
            return
        }

        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.delegate = self

        let doneAction = UNNotificationAction(
            identifier: IDs.actionDone,
            title: "I moved",
            options: []
        )
        let snoozeAction = UNNotificationAction(
            identifier: IDs.actionSnooze10,
            title: "Snooze 10 min",
            options: []
        )
        let stillnessCategory = UNNotificationCategory(
            identifier: IDs.stillnessCategory,
            actions: [snoozeAction, doneAction],
            intentIdentifiers: []
        )

        let fineAction = UNNotificationAction(
            identifier: IDs.actionDriftFine,
            title: "This is fine",
            options: []
        )
        let wrongAction = UNNotificationAction(
            identifier: IDs.actionDriftWrong,
            title: "Wrong",
            options: []
        )
        let driftCategory = UNNotificationCategory(
            identifier: IDs.driftCategory,
            actions: [fineAction, wrongAction],
            intentIdentifiers: []
        )

        notificationCenter.setNotificationCategories([stillnessCategory, driftCategory])
        notificationCenter.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        self.center = notificationCenter
    }

    public func clearStillnessAlerts() {
        let identifiers = [IDs.nudge, IDs.reminder]
        center?.removePendingNotificationRequests(withIdentifiers: identifiers)
        center?.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    public func sendStillnessNudge(elapsedSeconds: TimeInterval) {
        guard let center else { return }
        let minutes = max(1, Int(round(elapsedSeconds / 60.0)))
        let content = UNMutableNotificationContent()
        content.title = "Time for a quick shift"
        content.body = "You've been still for \(minutes) minutes. A small stretch or change of position helps."
        content.sound = .default
        content.categoryIdentifier = IDs.stillnessCategory

        let request = UNNotificationRequest(
            identifier: IDs.nudge,
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    public func sendStillnessReminder() {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = "Still in the same spot"
        content.body = "A quick shift counts — then Atlas - Shift will stay quiet until you move."
        content.sound = .default
        content.categoryIdentifier = IDs.stillnessCategory

        let request = UNNotificationRequest(
            identifier: IDs.reminder,
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    public func sendDriftNudge() {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = "Your head has crept forward"
        content.body = "You've drifted from your usual position for 5 minutes."
        content.sound = .default
        content.categoryIdentifier = IDs.driftCategory

        let request = UNNotificationRequest(
            identifier: "shift.drift.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionID = response.actionIdentifier
        Task { @MainActor [weak self] in
            switch actionID {
            case IDs.actionDone:
                self?.onAction?(.stillnessDone)
            case IDs.actionSnooze10:
                self?.onAction?(.stillnessSnooze10Min)
            case IDs.actionDriftFine:
                self?.onAction?(.driftThisIsFine)
            case IDs.actionDriftWrong:
                self?.onAction?(.driftWrong)
            default:
                break
            }
        }
        completionHandler()
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
