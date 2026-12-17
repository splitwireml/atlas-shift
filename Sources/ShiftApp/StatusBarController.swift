import AppKit
import Observation
import ShiftCore
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    private let model: AppModel
    private let updates = UpdateManager()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?

    init(model: AppModel) {
        self.model = model
        super.init()
        popover.behavior = .transient
        popover.delegate = self
    }

    func start() {
        guard statusItem == nil else { return }
        let prefKey = "NSStatusItem Preferred Position com.atlas.shift.menubar"
        if UserDefaults.standard.object(forKey: prefKey) == nil {
            UserDefaults.standard.set(160.0, forKey: prefKey)
        }
        let item = NSStatusBar.system.statusItem(withLength: 26)
        item.autosaveName = "com.atlas.shift.menubar"
        item.isVisible = true
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.setAccessibilityTitle("Shift")
            button.target = self
            button.action = #selector(togglePopover)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        updateIcon()
        updates.start()
    }

    func stop() {
        popover.close()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        withObservationTracking {
            button.image = MenuBarIconRenderer.render(for: model.state, isCameraActive: model.isCameraActive)
            button.toolTip = "Shift · \(model.statusHeadline)"
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.updateIcon() }
        }
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        model.refreshStatus()
        let view = MenuBarContentView(model: model, updates: updates,
            openSettings: { [weak self] in self?.showSettingsWindow() },
            close: { [weak self] in self?.popover.performClose(nil) })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.contentSize = host.sizeThatFits(in: NSSize(width: 352, height: 600))
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
        button.highlight(true)
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem?.button?.highlight(false)
        popover.contentViewController = nil
    }

    func showSettingsWindow() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(model: model, updates: updates))
            let window = NSWindow(contentViewController: host)
            window.title = "Shift Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.setSettingsPreviewOpen(false)
        settingsWindow = nil
    }
}
