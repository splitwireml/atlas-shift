import ShiftCore
import ShiftVision
import SwiftUI

/// Live camera + Vision skeleton overlay shown ONLY while Settings > Camera & Preview is open.
public struct KeypointPreviewView: View {
    public let previewFrame: PreviewFrame?
    public let distance: Double
    public let isCameraActive: Bool
    public let minConfidence: Double

    public init(
        previewFrame: PreviewFrame?,
        distance: Double,
        isCameraActive: Bool,
        minConfidence: Double = 0.35
    ) {
        self.previewFrame = previewFrame
        self.distance = distance
        self.isCameraActive = isCameraActive
        self.minConfidence = minConfidence
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .controlBackgroundColor))

                if let previewFrame {
                    Image(decorative: previewFrame.cgImage, scale: 1.0)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(x: -1, y: 1)
                        .overlay {
                            if let pose = previewFrame.pose { poseOverlay(pose: pose) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: isCameraActive ? "video" : "video.slash")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                        Text(isCameraActive ? "Waiting for next frame…" : "Camera paused")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 220)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
            )

            // Normalized distance gauge (1.0 = change threshold)
            HStack(spacing: 10) {
                Text("Movement meter")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                GeometryReader { proxy in
                    let clamped = min(1.5, max(0, distance))
                    let fillRatio = clamped / 1.5
                    let thresholdX = proxy.size.width * (1.0 / 1.5)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.2))
                        Capsule()
                            .fill(distance > 1.0 ? Color.orange : Color.accentColor)
                            .frame(width: proxy.size.width * fillRatio)
                        Rectangle()
                            .fill(Color.primary.opacity(0.6))
                            .frame(width: 1.5)
                            .offset(x: thresholdX)
                    }
                }
                .frame(height: 6)

                Text(String(format: "%.2f", distance))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(distance > 1.0 ? .orange : .secondary)
                    .frame(width: 36, alignment: .trailing)
            }

            Text("Live frames stay in memory. Shift never saves photos.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func poseOverlay(pose: BodyPoseSample) -> some View {
        Canvas { context, size in
            func toCanvasPoint(_ point: Point2D) -> CGPoint {
                // Mirror X to match preview image + flip Y from Vision bottom-left to SwiftUI top-left.
                CGPoint(
                    x: (1.0 - point.x) * size.width,
                    y: (1.0 - point.y) * size.height
                )
            }

            func drawLine(_ a: JointSample?, _ b: JointSample?) {
                guard let a, let b,
                      a.confidence >= minConfidence,
                      b.confidence >= minConfidence else { return }
                var path = Path()
                path.move(to: toCanvasPoint(a.point))
                path.addLine(to: toCanvasPoint(b.point))
                context.stroke(path, with: .color(.white.opacity(0.85)), lineWidth: 2)
            }

            drawLine(pose.leftShoulder, pose.rightShoulder)
            drawLine(pose.leftShoulder, pose.neck)
            drawLine(pose.rightShoulder, pose.neck)
            drawLine(pose.neck, pose.nose)
            drawLine(pose.nose, pose.leftEye)
            drawLine(pose.nose, pose.rightEye)
            drawLine(pose.leftEye, pose.leftEar)
            drawLine(pose.rightEye, pose.rightEar)

            let joints: [JointSample?] = [
                pose.nose, pose.leftEye, pose.rightEye,
                pose.leftEar, pose.rightEar, pose.neck,
                pose.leftShoulder, pose.rightShoulder
            ]

            for joint in joints {
                guard let joint, joint.confidence >= minConfidence else { continue }
                let center = toCanvasPoint(joint.point)
                let rect = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: rect), with: .color(.accentColor))
                context.stroke(Path(ellipseIn: rect), with: .color(.white), lineWidth: 1.5)
            }
        }
    }
}
