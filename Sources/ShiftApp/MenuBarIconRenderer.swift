import AppKit
import CoreGraphics
import Foundation
import ShiftCore

/// Renders a concrete 36×36 px (@2x) Retina monochrome template `NSImage`
/// aligned with `Resources/shift-menubar-icon.svg`.
@MainActor
public enum MenuBarIconRenderer {
    public static func render(for state: StillnessState, isCameraActive: Bool) -> NSImage {
        let pointSize: CGFloat = 18
        let scale: CGFloat = 2
        let pixelSize = Int(pointSize * scale)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return fallbackSymbolImage()
        }

        ctx.scaleBy(x: scale, y: scale)
        ctx.clear(CGRect(x: 0, y: 0, width: pointSize, height: pointSize))
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let center = CGPoint(x: pointSize * 0.5, y: pointSize * 0.5)
        let radius: CGFloat = 6.5

        switch state {
        case .paused, .away:
            drawCircleStroke(ctx: ctx, center: center, radius: radius, lineWidth: 1.65, alpha: 0.65)
            if case .paused = state {
                ctx.saveGState()
                ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
                ctx.setLineWidth(1.6)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: center.x - 4.3, y: center.y - 4.3))
                ctx.addLine(to: CGPoint(x: center.x + 4.3, y: center.y + 4.3))
                ctx.strokePath()
                ctx.restoreGState()
            }

        case .lowVisibility:
            ctx.saveGState()
            ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.8))
            ctx.setLineWidth(1.7)
            ctx.setLineDash(phase: 0, lengths: [3.0, 2.5])
            ctx.addEllipse(in: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            ctx.strokePath()
            ctx.restoreGState()
            if isCameraActive {
                drawHollowDot(ctx: ctx, center: center, radius: 1.6)
            }

        case .settling:
            drawCircleStroke(ctx: ctx, center: center, radius: radius, lineWidth: 1.7, alpha: 0.75)
            if isCameraActive {
                drawSolidDot(ctx: ctx, center: center, radius: 1.6)
            } else {
                drawHollowDot(ctx: ctx, center: center, radius: 1.6)
            }

        case .still(let elapsed, let threshold, _):
            let progress = threshold > 0 ? min(1.0, max(0.05, elapsed / threshold)) : 0.05
            drawCircleStroke(ctx: ctx, center: center, radius: radius, lineWidth: 1.7, alpha: 0.35)
            drawClockwiseArc(ctx: ctx, center: center, radius: radius, lineWidth: 1.85, progress: progress)
            if isCameraActive {
                drawSolidDot(ctx: ctx, center: center, radius: 1.55)
            }

        case .nudged:
            drawClockwiseArc(ctx: ctx, center: center, radius: radius, lineWidth: 2.0, progress: 1.0)
            if isCameraActive {
                drawSolidDot(ctx: ctx, center: center, radius: 2.0)
            }
        }

        guard let cgImage = ctx.makeImage() else {
            return fallbackSymbolImage()
        }

        let image = NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
        image.isTemplate = true
        return image
    }

    private static func drawCircleStroke(
        ctx: CGContext,
        center: CGPoint,
        radius: CGFloat,
        lineWidth: CGFloat,
        alpha: CGFloat
    ) {
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: alpha))
        ctx.setLineWidth(lineWidth)
        ctx.addEllipse(in: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawClockwiseArc(
        ctx: CGContext,
        center: CGPoint,
        radius: CGFloat,
        lineWidth: CGFloat,
        progress: Double
    ) {
        let clamped = min(1.0, max(0.0, progress))
        guard clamped > 0 else { return }

        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        if clamped >= 0.999 {
            ctx.addEllipse(in: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
        } else {
            let startAngle = CGFloat.pi * 0.5
            let endAngle = startAngle - CGFloat(clamped * 2.0 * Double.pi)
            ctx.addArc(
                center: center,
                radius: radius,
                startAngle: startAngle,
                endAngle: endAngle,
                clockwise: true
            )
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawSolidDot(ctx: CGContext, center: CGPoint, radius: CGFloat) {
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
        ctx.restoreGState()
    }

    private static func drawHollowDot(ctx: CGContext, center: CGPoint, radius: CGFloat) {
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
        ctx.setLineWidth(1.1)
        ctx.addEllipse(in: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func fallbackSymbolImage() -> NSImage {
        let img = NSImage(systemSymbolName: "circle.dotted", accessibilityDescription: "Atlas - Shift")
            ?? NSImage(size: NSSize(width: 18, height: 18))
        img.isTemplate = true
        return img
    }
}
