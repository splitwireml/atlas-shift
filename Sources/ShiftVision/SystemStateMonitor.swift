import AppKit
import CoreGraphics
import Foundation
import IOKit.ps

/// Snapshot of macOS power, lock, and sleep conditions affecting Shift auto-pause.
public struct SystemConditions: Equatable, Sendable {
    public var isScreenLocked: Bool
    public var isSystemAsleep: Bool
    public var isLowPowerMode: Bool
    public var isOnBattery: Bool

    public init(
        isScreenLocked: Bool = false,
        isSystemAsleep: Bool = false,
        isLowPowerMode: Bool = false,
        isOnBattery: Bool = false
    ) {
        self.isScreenLocked = isScreenLocked
        self.isSystemAsleep = isSystemAsleep
        self.isLowPowerMode = isLowPowerMode
        self.isOnBattery = isOnBattery
    }
}

/// Monitors macOS screen lock, system sleep/wake, Low Power Mode, and IOKit battery state,
/// plus HID idle time so Shift can wake capture after `.away` when the user returns.
@MainActor
public final class SystemStateMonitor {
    public private(set) var conditions: SystemConditions

    private var onChange: (@MainActor (SystemConditions) -> Void)?
    private var tokens: [NSObjectProtocol] = []
    private var distributedTokens: [NSObjectProtocol] = []
    private var powerSourceRunLoopSource: CFRunLoopSource?

    public init() {
        self.conditions = SystemConditions(
            isScreenLocked: false,
            isSystemAsleep: false,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            isOnBattery: Self.queryIsOnBattery()
        )
    }

    public func start(onChange: @escaping @MainActor (SystemConditions) -> Void) {
        stop()
        self.onChange = onChange

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        tokens.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.update { $0.isSystemAsleep = true }
                }
            }
        )
        tokens.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.update { $0.isSystemAsleep = false }
                }
            }
        )
        tokens.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.update { $0.isSystemAsleep = true }
                }
            }
        )
        tokens.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.update { $0.isSystemAsleep = false }
                }
            }
        )

        tokens.append(
            NotificationCenter.default.addObserver(
                forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                Task { @MainActor in
                    self?.update { $0.isLowPowerMode = lowPower }
                }
            }
        )

        let distributedCenter = DistributedNotificationCenter.default()
        distributedTokens.append(
            distributedCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.update { $0.isScreenLocked = true }
                }
            }
        )
        distributedTokens.append(
            distributedCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.update { $0.isScreenLocked = false }
                }
            }
        )

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ contextPointer in
            guard let contextPointer else { return }
            let monitor = Unmanaged<SystemStateMonitor>.fromOpaque(contextPointer).takeUnretainedValue()
            let onBattery = SystemStateMonitor.queryIsOnBattery()
            Task { @MainActor in
                monitor.update { $0.isOnBattery = onBattery }
            }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSourceRunLoopSource = source
        }

        // Emit initial snapshot
        onChange(conditions)
    }

    public func stop() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for token in tokens {
            workspaceCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        tokens.removeAll()

        let distributedCenter = DistributedNotificationCenter.default()
        for token in distributedTokens {
            distributedCenter.removeObserver(token)
        }
        distributedTokens.removeAll()

        if let source = powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSourceRunLoopSource = nil
        }
        onChange = nil
    }

    public static func queryIsOnBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeRetainedValue() as String? else {
            return false
        }
        return type == kIOPSBatteryPowerValue
    }

    /// Seconds elapsed since the last keyboard/mouse/trackpad event across the user session.
    public static func secondsSinceLastUserInput() -> TimeInterval {
        let anyInput = CGEventType(rawValue: ~0) ?? .mouseMoved
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    private func update(_ mutate: (inout SystemConditions) -> Void) {
        var next = conditions
        mutate(&next)
        guard next != conditions else { return }
        conditions = next
        onChange?(next)
    }
}
