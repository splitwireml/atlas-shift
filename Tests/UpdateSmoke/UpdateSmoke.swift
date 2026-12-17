import AppKit
import CryptoKit

/// Disposable host using the real update coordinator, without any capture code.
@main @MainActor
final class UpdateSmoke: NSObject, NSApplicationDelegate {
    let updates = UpdateManager()

    static func main() throws {
        if CommandLine.arguments.contains("--public") {
            guard let line = readLine(), let seed = Data(base64Encoded: line) else { exit(1) }
            let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
            print(key.publicKey.rawRepresentation.base64EncodedString())
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = UpdateSmoke()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    static func labels(in view: NSView) -> String {
        let label = (view as? NSTextField)?.stringValue ?? ""
        return ([label] + view.subviews.map { labels(in: $0) }).joined(separator: " ")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let reject = CommandLine.arguments.contains("--expect-rejection")
        let manual = CommandLine.arguments.contains("--manual")
        if !manual && !CommandLine.arguments.contains("--disable") {
            UserDefaults.standard.removeObject(forKey: "SUAutomaticallyUpdate")
            UserDefaults.standard.removeObject(forKey: "SUEnableAutomaticChecks")
            UserDefaults.standard.removeObject(forKey: "SULastCheckTime")
        }
        updates.start()
        precondition(updates.unavailableReason == nil)
        if manual {
            precondition(!updates.checksAutomatically && !updates.installsAutomatically)
            print("Preferences persisted across launches")
            // The standard "up to date" panel uses a nested modal run loop.
            let observer = Timer(timeInterval: 0.2, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let window = NSApp.modalWindow, let content = window.contentView else { return }
                    let message = Self.labels(in: content)
                    print(message)
                    exit(message.lowercased().contains("up to date") || message.lowercased().contains("newest version") ? 0 : 1)
                }
            }
            RunLoop.main.add(observer, forMode: .common)
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { exit(3) }
            updates.check()
            return
        }
        precondition(updates.checksAutomatically && updates.installsAutomatically)
        if CommandLine.arguments.contains("--disable") {
            updates.setInstallation(false)
            updates.setChecks(false)
            precondition(!updates.checksAutomatically && !updates.installsAutomatically)
            NSApp.terminate(nil)
            return
        }
        Task {
            for _ in 0..<150 {
                try? await Task.sleep(for: .milliseconds(200))
                if let error = updates.lastFailure {
                    print("Check failed", error)
                    exit(reject ? 0 : 1)
                }
                if let version = updates.availableVersion {
                    precondition(!reject)
                    print("Staged", version)
                    NSApp.terminate(nil)
                    return
                }
            }
            print("Timed out waiting for Sparkle")
            exit(2)
        }
    }
}
