import CoreImage
import ORTBridge
import Vision

/// One exposure-corrected frame. Only a verified cutout can enter either
/// 3D estimator. Neither the frame nor the cutout is stored on the pipeline.
struct Detection {
    let image: CGImage
    let light: Int
    let vision2D: Bool?
    let face: VNFaceObservation?
    let joints: [Landmark]
    let body: Body?
    let poseMS: Int
    let hint: String
    let cutout: Cutout?
}

struct Cutout {
    let image: CGImage
    let body: Body
    let mask: SubjectMask
}

/// Owned by one serial analyzer. The Lab retains sessions for live video.
/// A menu-bar snapshot can instead scope the pipeline to a single call.
final class PosePipeline {
    private let models: LabONNX
    private let context = CIContext(options: [.cacheIntermediates: false])

    init(directory: URL) throws {
        models = try LabONNX(pose: directory.appendingPathComponent("pose.onnx").path,
                             depth: directory.appendingPathComponent("depth.onnx").path,
                             blaze: directory.appendingPathComponent("blazepose.onnx").path)
    }

    func detect(_ source: CGImage, prior: SubjectAnchor?, diagnostics: Bool = false) throws -> Detection {
        let (image, light) = corrected(source)
        let bounds = image.bounds
        let faces = VNDetectFaceRectanglesRequest()
        let vision = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try? handler.perform([faces])
        let visionSucceeded = diagnostics && (try? handler.perform([vision])) != nil
        let vision2D = vision.results?.contains { pose in
            guard let points = try? pose.recognizedPoints(.all) else { return false }
            return [VNHumanBodyPoseObservation.JointName.leftShoulder, .rightShoulder, .nose].allSatisfy {
                (points[$0]?.confidence ?? 0) >= 0.35
            }
        } ?? false
        let facesFound = (faces.results ?? []).filter { $0.confidence >= 0.4 }
        let boxes = facesFound.map {
            let b = $0.boundingBox
            return CGRect(x: b.minX*bounds.width, y: (1-b.maxY)*bounds.height,
                          width: b.width*bounds.width, height: b.height*bounds.height)
        }
        let diagnostic = visionSucceeded ? vision2D : nil
        func skip(_ guidance: String, face: VNFaceObservation? = nil) -> Detection {
            Detection(image: image, light: light, vision2D: diagnostic, face: face,
                      joints: [], body: nil, poseMS: 0, hint: guidance, cutout: nil)
        }
        if light < 3 { return skip("Too dark. Add a little light in front of you.") }
        let index = SubjectAnchor.select(boxes, in: bounds, prior: prior)
        if !boxes.isEmpty && index == nil {
            return skip("Center yourself so one face stands out.")
        }
        let selected = index.map { facesFound[$0] }
        if let index, abs(facesFound[index].yaw?.doubleValue ?? 0) > 0.45 {
            return skip("Face the camera to compare scale.", face: selected)
        }
        let face = index.map { boxes[$0] }
        let others = boxes.indices.filter { $0 != index }.map { boxes[$0] }

        let start = ProcessInfo.processInfo.systemUptime
        var crops: [CGRect] = []
        if let face {
            let w = face.width*4.4
            crops.append(CGRect(x: face.midX-w/2, y: face.minY-face.height*0.45, width: w, height: w*4/3))
        }
        let w = min(bounds.width, bounds.height*1.22)
        let x = max(0, min(bounds.width-w, (face?.midX ?? prior?.nose.x ?? bounds.midX)-w/2))
        crops.append(CGRect(x: x, y: -0.06*bounds.height, width: w, height: w*4/3))
        var joints: [Landmark] = []
        var body: Body?
        for crop in crops {
            let tensor = try image.input(crop, width: 192, height: 256)
            joints = Landmark.decode(try models.runPose(tensor), in: crop)
            body = Body(joints, image: bounds, face: face)
            if body != nil { break }
        }
        let p = ProcessInfo.processInfo.systemUptime
        guard let body, prior?.matches(body) ?? (abs(body.nose.x-bounds.midX) < bounds.width*0.34) else {
            return skip("Center your face and show both shoulders.", face: selected)
        }

        let poseMS = Int((p-start)*1000)
        let cutout: Cutout?
        let hint: String
        if let mask = try? SubjectMask.isolate(body, in: image, handler: handler, otherFaces: others) {
            let isolated = try mask.applying(to: image).framed(body.subjectCrop, size: 512)
            cutout = Cutout(image: isolated, body: body, mask: mask)
            hint = ""
        } else {
            hint = "Need a clear outline around both shoulders."
            guard boxes.count == 1 else { return skip(hint) }
            cutout = nil
        }
        return Detection(image: image, light: light, vision2D: diagnostic, face: selected, joints: joints,
                         body: body, poseMS: poseMS, hint: hint, cutout: cutout)
    }

    func depth(_ subject: Cutout) throws -> DepthMap {
        let side = 280
        let pixels = try subject.image.input(subject.image.bounds, width: side, height: side)
        let plane = try models.runDepth(pixels, width: side, height: side)
        return try DepthMap(plane, mask: subject.mask, width: side, height: side, area: subject.body.subjectCrop)
    }

    func blaze(_ subject: Cutout) -> Skeleton? {
        let crop = Skeleton.blazeCrop(subject.body)
        let area = subject.body.subjectCrop
        let scale = Double(subject.image.width)/area.width
        let inputArea = CGRect(x: (crop.minX-area.minX)*scale, y: (crop.minY-area.minY)*scale,
                               width: crop.width*scale, height: crop.height*scale)
        guard let input = try? subject.image.input(inputArea, width: 256, height: 256, interleavedRGB: true),
              let output = try? models.runBlaze(input) else { return nil }
        return Skeleton.blaze(output, crop: crop, body: subject.body)
    }

    private func corrected(_ image: CGImage) -> (CGImage, Int) {
        let ci = CIImage(cgImage: image)
        let region = ci.extent.insetBy(dx: ci.extent.width*0.25, dy: ci.extent.height*0.2)
        let average = ci.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: region)])
        var rgba = [UInt8](repeating: 0, count: 4)
        context.render(average, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let light = (Int(rgba[0])*21 + Int(rgba[1])*72 + Int(rgba[2])*7)/255
        guard light < 30 else { return (image, light) }
        let ev = min(2.0, 2*log2(30.0/Double(max(1, light))))
        let lifted = ci.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev])
        return (context.createCGImage(lifted, from: ci.extent) ?? image, light)
    }
}
