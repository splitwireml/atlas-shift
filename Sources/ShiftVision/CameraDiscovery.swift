import AVFoundation
import Foundation

/// Metadata describing an available video capture device.
public struct CameraInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isExternal: Bool

    public init(id: String, name: String, isExternal: Bool) {
        self.id = id
        self.name = name
        self.isExternal = isExternal
    }
}

/// Enumerates built-in, external, and Continuity cameras on macOS.
public enum CameraDiscovery {
    public static func availableCameras() -> [CameraInfo] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        return session.devices.map { device in
            CameraInfo(
                id: device.uniqueID,
                name: device.localizedName,
                isExternal: device.deviceType == .external || device.deviceType == .continuityCamera
            )
        }
    }

    public static func resolveDevice(for cameraID: String?) -> AVCaptureDevice? {
        let cameras = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices

        if let cameraID, let match = cameras.first(where: { $0.uniqueID == cameraID }) {
            return match
        }
        return AVCaptureDevice.default(for: .video) ?? cameras.first
    }
}
