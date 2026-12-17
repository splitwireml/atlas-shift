import CoreGraphics
import Foundation
import ImageIO

struct LabError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension CGImage {
    static func read(_ url: URL) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1440
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw LabError("Couldn’t read that picture.") }
        return image
    }

    var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    // A fixed canvas keeps the silhouette and padding similar across changes
    // in distance. The crop is applied only after isolating the subject.
    func framed(_ area: CGRect, size: Int) throws -> CGImage {
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw LabError("Couldn’t prepare the subject crop.") }
        let gray = CGFloat(SubjectMask.background) / 255
        context.setFillColor(red: gray, green: gray, blue: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        drawCrop(area, into: context)
        guard let framed = context.makeImage() else { throw LabError("Couldn’t frame the subject.") }
        return framed
    }

    private func drawCrop(_ area: CGRect, into context: CGContext) {
        let sx = Double(context.width)/area.width, sy = Double(context.height)/area.height
        context.interpolationQuality = .high
        context.draw(self, in: CGRect(x: -area.minX*sx, y: (area.maxY-bounds.height)*sy,
                                      width: bounds.width*sx, height: bounds.height*sy))
    }

    // The same top-left pixel coordinates are used for model crops, joint
    // decoding, patch sampling and overlays. Pad outside the image with black.
    func input(_ area: CGRect, width w: Int, height h: Int, interleavedRGB: Bool = false) throws -> Data {
        let count = w*h
        var pixels = [UInt8](repeating: 0, count: 4*count)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: w, height: h,
                    bitsPerComponent: 8, bytesPerRow: 4*w, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw LabError("Couldn’t prepare the input tensor.")
            }
            drawCrop(area, into: context)
        }
        var tensor = Data(count: count*3*MemoryLayout<Float>.size)
        tensor.withUnsafeMutableBytes { bytes in
            let floats = bytes.bindMemory(to: Float.self)
            if interleavedRGB {
                for i in 0..<count {
                    for channel in 0..<3 { floats[i*3+channel] = Float(pixels[i*4+channel])/255 }
                }
                return
            }
            for i in 0..<count {
                floats[i] = (Float(pixels[i*4])-123.675)/58.395
                floats[count+i] = (Float(pixels[i*4+1])-116.28)/57.12
                floats[2*count+i] = (Float(pixels[i*4+2])-103.53)/57.375
            }
        }
        return tensor
    }
}

struct Landmark: Sendable {
    let point: CGPoint
    let score: Double

    static func decode(_ output: Data, in crop: CGRect) -> [Landmark] {
        output.withUnsafeBytes { bytes in
            let values = bytes.bindMemory(to: Float.self)
            func peak(_ offset: Int, _ size: Int) -> (Double, Double) {
                var best = offset
                for i in offset..<(offset+size) where values[i] > values[best] { best = i }
                return (Double(best-offset)/Double(size), Double(values[best]))
            }
            return (0..<7).map { joint in
                let (x, sx) = peak(joint*384, 384)
                let (y, sy) = peak(17*384+joint*512, 512)
                return Landmark(point: CGPoint(x: crop.minX+x*crop.width, y: crop.minY+y*crop.height),
                                score: min(sx, sy))
            }
        }
    }
}

struct Body {
    let nose, left, right, chest: CGPoint
    let eyes, shoulders: Double
    var neckBase: CGPoint { CGPoint(x: (left.x+right.x)/2, y: (left.y+right.y)/2) }

    var subjectCrop: CGRect {
        let side = 2.2*shoulders
        return CGRect(x: neckBase.x-side/2, y: nose.y-0.54*shoulders, width: side, height: side)
    }

    var chestPatches: [CGPoint] {
        [-0.10, 0, 0.10].map { CGPoint(x: chest.x + $0*shoulders, y: chest.y) }
    }

    func cheek(_ ear: CGPoint) -> CGPoint {
        CGPoint(x: 0.72*ear.x+0.28*nose.x, y: 0.72*ear.y+0.28*nose.y)
    }

    func inner(_ p: CGPoint) -> CGPoint {
        CGPoint(x: 0.76*p.x + 0.24*chest.x, y: p.y + 0.035*shoulders)
    }

    init?(_ joints: [Landmark], image: CGRect, face: CGRect?) {
        guard joints.count >= 7, [0,1,2,5,6].allSatisfy({ joints[$0].score > 0.27 && image.contains(joints[$0].point) })
        else { return nil }
        nose = joints[0].point
        left = joints[5].point
        right = joints[6].point
        let eyeL = joints[1].point, eyeR = joints[2].point
        eyes = hypot(eyeL.x-eyeR.x, eyeL.y-eyeR.y)
        shoulders = hypot(left.x-right.x, left.y-right.y)
        let mid = CGPoint(x: (left.x+right.x)/2, y: (left.y+right.y)/2)
        chest = CGPoint(x: mid.x, y: mid.y+0.19*shoulders)
        guard eyes > max(10, image.width*0.016), shoulders > 0.12*image.width,
              (0.085...0.36).contains(eyes/shoulders), abs(left.y-right.y) < 0.45*shoulders,
              abs(nose.x-mid.x) < shoulders*0.43, mid.y > nose.y + shoulders*0.09,
              eyeL.y < nose.y, eyeR.y < nose.y else { return nil }
        if let face, !face.insetBy(dx: -face.width*0.15, dy: -face.height*0.15).contains(nose) { return nil }
    }
}

struct DepthMap {
    let image: CGRect
    let width, height: Int
    let values: [Float]
    let inside: [Bool]
    let low, spread: Double

    init(_ data: Data, mask: SubjectMask, width: Int, height: Int, area: CGRect? = nil) throws {
        let image = area ?? CGRect(x: 0, y: 0, width: mask.width, height: mask.height)
        self.image = image
        self.width = width
        self.height = height
        values = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard values.count == width*height, values.allSatisfy(\.isFinite) else {
            throw LabError("Depth model returned an invalid map.")
        }
        let selected = mask.sampled(width: width, height: height, area: image)
        inside = selected
        let v = values
        let sample = v.indices.compactMap { selected[$0] ? v[$0] : nil }.sorted()
        // Predicted values outside the silhouette never contribute, including
        // to the color scale or the denominator of a comparison.
        if sample.count < 64 {
            low = 0
            spread = 0
        } else {
            low = Double(sample[sample.count/20])
            spread = Double(sample[sample.count*19/20]) - low
        }
    }

    func patch(_ point: CGPoint, radius: Int) -> Double? {
        guard image.contains(point) else { return nil }
        let x = Int((point.x-image.minX)/image.width*Double(width))
        let y = Int((point.y-image.minY)/image.height*Double(height))
        guard x >= radius, y >= radius, x+radius < width, y+radius < height else { return nil }
        guard inside[y*width+x] else { return nil }
        var pixels: [Double] = []
        for row in y-radius...y+radius {
            for col in x-radius...x+radius where inside[row*width+col] { pixels.append(Double(values[row*width+col])) }
        }
        let side = 2*radius+1
        return pixels.count*4 >= side*side*3 ? pixels.median : nil
    }

    func profile(_ body: Body) -> (torso: DepthProfile?, gap: Double?) {
        let radius = max(2, Int(body.shoulders/image.width*Double(width)*0.027))
        // Shift shoulder samples inwards to stay off the silhouette.
        guard let head = patch(body.nose, radius: radius),
              let left = patch(body.inner(body.left), radius: radius),
              let right = patch(body.inner(body.right), radius: radius) else { return (nil, nil) }
        guard spread > 0.0001, abs(left-right) < 0.55*spread else { return (nil, nil) }
        let shoulder = (left+right)/2
        let gap = (head-shoulder)/spread
        let torso = patch(body.chest, radius: radius).flatMap {
            DepthProfile(nose: head, shoulders: shoulder, chest: $0, spread: spread)
        }
        return (torso, abs(gap) < 1.5 ? gap : nil)
    }

    func render() throws -> CGImage {
        // A fixed indigo-to-mint palette, scaled to this frame’s 5th–95th percentiles.
        let palette = [(20, 24, 48), (62, 60, 129), (39, 137, 173), (77, 211, 180), (247, 246, 173)]
        var rgba = [UInt8](repeating: 255, count: values.count*4)
        for (i, value) in values.enumerated() {
            guard inside[i] else {
                rgba[i*4] = 17
                rgba[i*4+1] = 19
                rgba[i*4+2] = 22
                continue
            }
            let t = max(0, min(4, (Double(value)-low)/max(spread, 0.0001)*4))
            let j = min(3, Int(t)), f = t-Double(j)
            let a = palette[j], b = palette[j+1]
            func blend(_ x: Int, _ y: Int) -> UInt8 { UInt8(Double(x)+Double(y-x)*f) }
            rgba[i*4] = blend(a.0,b.0)
            rgba[i*4+1] = blend(a.1,b.1)
            rgba[i*4+2] = blend(a.2,b.2)
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let map = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width*4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw LabError("Couldn’t display the depth map.") }
        return map
    }
}
