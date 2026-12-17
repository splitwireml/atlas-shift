import AppKit
import Combine
#if SHIFT_UPDATES
import Sparkle
#endif

/// One updater for the whole process. Sparkle owns the schedule and preferences.
@MainActor
final class UpdateManager: NSObject, ObservableObject {
    @Published private(set) var canCheck = false
    @Published private(set) var checksAutomatically = false
    @Published private(set) var installsAutomatically = false
    @Published private(set) var lastCheck: Date?
    @Published private(set) var availableVersion: String?
    @Published private(set) var unavailableReason: String?
    @Published private(set) var lastFailure: String?
    let isLocal = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String)
        .flatMap { URL(string: $0) }?.host == "127.0.0.1"

    var actionTitle: String {
        if let availableVersion { return "Update to \(availableVersion)…" }
        return canCheck || unavailableReason != nil ? "Check for Updates…" : "Checking for updates…"
    }

    #if SHIFT_UPDATES
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: self
    )
    #endif

    func start() {
        #if SHIFT_UPDATES
        let updater = controller.updater
        do {
            try updater.start()
            updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
            updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checksAutomatically)
            updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$installsAutomatically)
            updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastCheck)
        } catch {
            unavailableReason = error.localizedDescription
        }
        #else
        unavailableReason = "Install the bundled version of Shift to receive updates."
        #endif
    }

    func check() {
        #if SHIFT_UPDATES
        guard controller.updater.canCheckForUpdates else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
        #endif
    }

    func setChecks(_ enabled: Bool) {
        #if SHIFT_UPDATES
        controller.updater.automaticallyChecksForUpdates = enabled
        #endif
    }

    func setInstallation(_ enabled: Bool) {
        #if SHIFT_UPDATES
        controller.updater.automaticallyDownloadsUpdates = enabled
        #endif
    }
}

#if SHIFT_UPDATES
extension UpdateManager: @preconcurrency SPUStandardUserDriverDelegate, SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        availableVersion = item.displayVersionString
        return false
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        lastFailure = nil
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let issue = error as NSError
        if issue.domain == SUSparkleErrorDomain &&
            (issue.code == SUError.noUpdateError.rawValue || issue.code == SUError.installationCanceledError.rawValue) {
            return
        }
        lastFailure = error.localizedDescription
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !state.userInitiated { availableVersion = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
#endif
