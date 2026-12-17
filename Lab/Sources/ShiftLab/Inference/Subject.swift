import CoreGraphics
import Foundation
import Vision

/// Image-space association only. Vision's instance numbers are local to a frame.
struct SubjectAnchor: Sendable {
    let nose: CGPoint
    let span: Double

    init(_ body: Body) {
        nose = body.nose
        span = body.shoulders
    }

    func matches(_ body: Body) -> Bool {
        hypot(body.nose.x-nose.x, body.nose.y-nose.y) < 0.36*span &&
            (0.60...1.65).contains(body.shoulders/span)
    }

    static func select(_ faces: [CGRect], in bounds: CGRect, prior: Self?) -> Int? {
        // Prefer a prominent, central face at acquisition. Once acquired,
        // a new passenger must not win just by having a larger face.
        let ranked = faces.indices.compactMap { i -> (index: Int, score: Double)? in
            let f = faces[i]
            let offset = Double(abs(f.midX - bounds.midX) / bounds.width)
            guard offset < 0.34, f.width > bounds.width*0.055 else { return nil }
            if let prior {
                let distance = hypot(f.midX-prior.nose.x, f.midY-prior.nose.y)/prior.span
                guard distance < 0.36, (0.17...0.86).contains(f.width/prior.span) else { return nil }
                return (i, 1-distance*2)
            }
            return (i, Double(f.width) / (1 + 8 * offset * offset))
        }.sorted { $0.score > $1.score }
        guard let first = ranked.first,
              ranked.count == 1 || first.score > ranked[1].score*1.18 else { return nil }
        return first.index
    }
}

/// A hard, source-resolution matte. Apply it before any resampling so the
/// resize filter cannot mix passengers or scenery into the depth tensor.
struct SubjectMask {
    static let background: UInt8 = 120
    let width, height: Int
    let inside: [Bool]

    static func isolate(_ body: Body, in image: CGImage, handler: VNImageRequestHandler,
                        otherFaces: [CGRect]) throws -> Self? {
        let request = VNGeneratePersonInstanceMaskRequest()
        try handler.perform([request])
        guard let observation = request.results?.first else { return nil }
        let labels = observation.instanceMask
        guard CVPixelBufferGetPixelFormatType(labels) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(labels, .readOnly) == kCVReturnSuccess else { return nil }
        let id: Int
        do {
            defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(labels) else { return nil }
            let x = Int(body.nose.x*Double(CVPixelBufferGetWidth(labels))/Double(image.width))
            let y = Int(body.nose.y*Double(CVPixelBufferGetHeight(labels))/Double(image.height))
            id = Int(base.load(fromByteOffset: y*CVPixelBufferGetBytesPerRow(labels)+x, as: UInt8.self))
        }
        guard id != 0, observation.allInstances.contains(id) else { return nil }
        let pixels = try observation.generateScaledMaskForImage(forInstances: IndexSet(integer: id), from: handler)
        let w = image.width, h = image.height
        guard CVPixelBufferGetWidth(pixels) == w, CVPixelBufferGetHeight(pixels) == h,
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_OneComponent32Float,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        let span = body.shoulders
        let roi = image.bounds.intersection(CGRect(x: body.chest.x-0.70*span, y: body.nose.y-0.55*span,
            width: 1.40*span, height: body.chest.y-body.nose.y+0.75*span)).integral
        var mask = [Bool](repeating: false, count: w*h)
        for y in Int(roi.minY)..<Int(roi.maxY) {
            let row = (base+y*stride).assumingMemoryBound(to: Float.self)
            for x in Int(roi.minX)..<Int(roi.maxX) where row[x] >= 0.80 {
                mask[y*w+x] = true
            }
        }
        let result = SubjectMask(width: w, height: h, inside: mask)
        return result.matches(body, excluding: otherFaces) ? result : nil
    }

    func contains(_ p: CGPoint) -> Bool {
        p.x >= 0 && p.x < Double(width) && p.y >= 0 && p.y < Double(height)
            && inside[Int(p.y)*width+Int(p.x)]
    }

    func matches(_ body: Body, excluding others: [CGRect]) -> Bool {
        guard contains(body.nose), contains(body.inner(body.left)), contains(body.inner(body.right)) else { return false }
        // A second face in this matte suggests two instances were merged.
        for rect in others {
            for y in [rect.minY, rect.midY, rect.maxY] {
                for x in [rect.minX, rect.midX, rect.maxX] where contains(CGPoint(x: x, y: y)) { return false }
            }
        }
        return true
    }

    func applying(to source: CGImage) throws -> CGImage {
        guard source.width == width, source.height == height, inside.count == width*height,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width*4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self) else {
            throw LabError("Couldn’t prepare the subject cutout.")
        }
        ctx.draw(source, in: source.bounds)
        for i in inside.indices where !inside[i] {
            bytes[4*i] = Self.background
            bytes[4*i+1] = Self.background
            bytes[4*i+2] = Self.background
        }
        guard let cutout = ctx.makeImage() else { throw LabError("Couldn’t isolate the subject.") }
        return cutout
    }

    func sampled(width w: Int, height h: Int, area: CGRect? = nil) -> [Bool] {
        let rect = area ?? CGRect(x: 0, y: 0, width: width, height: height)
        var mask = [Bool](repeating: false, count: w*h)
        for y in 0..<h {
            let sy = Int(floor(rect.minY+(Double(y)+0.5)*rect.height/Double(h)))
            guard (0..<height).contains(sy) else { continue }
            for x in 0..<w {
                let sx = Int(floor(rect.minX+(Double(x)+0.5)*rect.width/Double(w)))
                if (0..<width).contains(sx) { mask[y*w+x] = inside[sy*width+sx] }
            }
        }
        return mask
    }
}
