import CoreMediaIO
import Foundation

/// Status of a single CoreMediaIO video device.
public struct CameraDeviceRunningState: Equatable, Sendable {
    public let deviceID: CMIOObjectID
    public let uid: String?
    public let isRunningSomewhere: Bool

    public init(deviceID: CMIOObjectID, uid: String?, isRunningSomewhere: Bool) {
        self.deviceID = deviceID
        self.uid = uid
        self.isRunningSomewhere = isRunningSomewhere
    }
}

/// Inspects CoreMediaIO `kCMIODevicePropertyDeviceIsRunningSomewhere` to detect
/// when another application (such as Zoom, FaceTime, or Meet) holds a camera.
public final class CameraBusyMonitor: @unchecked Sendable {
    public init() {}

    public static func queryRunningCameraDevices() -> [CameraDeviceRunningState] {
        var devicesAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )

        var dataSize: UInt32 = 0
        let systemObject = CMIOObjectID(kCMIOObjectSystemObject)
        let sizeStatus = CMIOObjectGetPropertyDataSize(
            systemObject,
            &devicesAddress,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == kCMIOHardwareNoError, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<CMIOObjectID>.stride
        var deviceIDs = [CMIOObjectID](repeating: 0, count: count)
        var dataUsed: UInt32 = 0
        let devicesStatus = deviceIDs.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else { return OSStatus(kCMIOHardwareUnspecifiedError) }
            return CMIOObjectGetPropertyData(
                systemObject,
                &devicesAddress,
                0,
                nil,
                dataSize,
                &dataUsed,
                baseAddress
            )
        }
        guard devicesStatus == kCMIOHardwareNoError else {
            return []
        }

        return deviceIDs.compactMap { deviceID -> CameraDeviceRunningState? in
            guard hasVideoInputStream(deviceID: deviceID) else { return nil }
            let running = isDeviceRunningSomewhere(deviceID: deviceID)
            let uid = deviceUID(deviceID: deviceID)
            return CameraDeviceRunningState(deviceID: deviceID, uid: uid, isRunningSomewhere: running)
        }
    }

    /// Determines whether an external app is actively holding a camera.
    /// When Shift itself is currently running on `activeCameraUID`, that camera's
    /// `isRunningSomewhere` reflects Shift unless another camera is also active.
    public static func isOtherAppUsingCamera(
        shiftSessionActive: Bool,
        activeCameraUID: String?
    ) -> Bool {
        let states = queryRunningCameraDevices()
        if !shiftSessionActive {
            return states.contains { $0.isRunningSomewhere }
        }
        return states.contains { state in
            guard state.isRunningSomewhere else { return false }
            if let activeCameraUID, state.uid == activeCameraUID {
                return false
            }
            return true
        }
    }

    private static func hasVideoInputStream(deviceID: CMIOObjectID) -> Bool {
        var streamsAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyStreams),
            mScope: CMIOObjectPropertyScope(kCMIODevicePropertyScopeInput),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        let status = CMIOObjectGetPropertyDataSize(deviceID, &streamsAddress, 0, nil, &dataSize)
        return status == kCMIOHardwareNoError && dataSize > 0
    }

    private static func isDeviceRunningSomewhere(deviceID: CMIOObjectID) -> Bool {
        var runningAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var isRunning: UInt32 = 0
        var dataUsed: UInt32 = 0
        let status = CMIOObjectGetPropertyData(
            deviceID,
            &runningAddress,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &dataUsed,
            &isRunning
        )
        return status == kCMIOHardwareNoError && isRunning != 0
    }

    private static func deviceUID(deviceID: CMIOObjectID) -> String? {
        var uidAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceUID),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var uid: Unmanaged<CFString>?
        var dataUsed: UInt32 = 0
        let status = CMIOObjectGetPropertyData(
            deviceID,
            &uidAddress,
            0,
            nil,
            UInt32(MemoryLayout<Unmanaged<CFString>?>.size),
            &dataUsed,
            &uid
        )
        guard status == kCMIOHardwareNoError, let value = uid?.takeRetainedValue() else {
            return nil
        }
        return value as String
    }
}
