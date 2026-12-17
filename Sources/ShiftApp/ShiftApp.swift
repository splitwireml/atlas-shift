import AppKit

@MainActor
final class ShiftAppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private lazy var statusBarController = StatusBarController(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusBarController.start()
        #if SHIFT_PROFILE
        Task { @MainActor in
            do {
                try await model.profileSnapshots()
                statusBarController.stop()
                exit(0)
            } catch {
                print("Snapshot check failed", error)
                exit(1)
            }
        }
        #else
        model.start()
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBarController.showSettingsWindow()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await model.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusBarController.stop()
    }
}

@main
enum ShiftAppMain {
    static func main() {
        // Let distribution checks exercise the real loader without camera or UI access.
        if CommandLine.arguments.dropFirst().first == "--version" {
            print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")
            return
        }
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = ShiftAppDelegate()
            app.delegate = delegate
            withExtendedLifetime(delegate) {
                app.run()
            }
        }
    }
}
