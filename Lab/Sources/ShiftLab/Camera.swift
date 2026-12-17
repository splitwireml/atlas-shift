@preconcurrency import AVFoundation
import CoreImage
import ShiftVision

/// All session state and delegate callbacks use one serial queue. The consumer
/// sees one selected frame per burst, with no backlog of unprocessed pictures.
final class LabCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    typealias Frames = AsyncThrowingStream<CGImage, Error>
    private let queue = DispatchQueue(label: "com.atlas.shift.lab.camera", qos: .userInitiated)
    private let context = CIContext()
    private var session: AVCaptureSession?
    private var output: Frames.Continuation?
    private var firstTime: Double?
    private var burstStart = 0.0
    private var lastReceived = 0.0
    private var best: (quality: Double, frame: CVPixelBuffer)?

    func frames() async throws -> Frames {
        guard await CameraCaptureActor.requestAccess() else {
            throw LabError("Allow camera access for Shift Lab in System Settings → Privacy & Security → Camera.")
        }
        try Task.checkCancellation()
        let pipe = Frames.makeStream(bufferingPolicy: .bufferingNewest(1))
        pipe.continuation.onTermination = { [weak self] _ in self?.stop() }
        queue.async { [self] in
            do {
                output = pipe.continuation
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified) else {
                    throw LabError("The built-in camera isn’t available.")
                }
                let busy = CameraBusyMonitor.queryRunningCameraDevices()
                guard !busy.contains(where: { $0.uid == device.uniqueID && $0.isRunningSomewhere }) else {
                    throw LabError("The built-in camera is busy. Pause Shift or your video call and retry.")
                }
                let capture = AVCaptureSession()
                let input = try AVCaptureDeviceInput(device: device)
                let video = AVCaptureVideoDataOutput()
                video.alwaysDiscardsLateVideoFrames = true
                video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
                video.setSampleBufferDelegate(self, queue: queue)
                guard capture.canAddInput(input) else { throw LabError("Couldn’t connect the built-in camera.") }
                capture.addInput(input)
                if capture.canSetSessionPreset(.hd1280x720) { capture.sessionPreset = .hd1280x720 }
                guard capture.canAddOutput(video) else { throw LabError("Couldn’t read camera frames.") }
                capture.addOutput(video)
                session = capture
                capture.startRunning()
                lastReceived = ProcessInfo.processInfo.systemUptime
                checkTimeout()
            } catch { finish(error) }
        }
        return pipe.stream
    }

    private func checkTimeout() {
        queue.asyncAfter(deadline: .now()+2) { [weak self] in
            guard let self, session != nil else { return }
            if ProcessInfo.processInfo.systemUptime-lastReceived > 5 {
                finish(LabError("Camera interrupted. Try starting it again."))
            } else { checkTimeout() }
        }
    }

    func stop() {
        queue.async { [self] in finish(nil) }
    }

    private func finish(_ error: Error?) {
        session?.stopRunning()
        session = nil
        best = nil
        output?.finish(throwing: error)
        output = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer), session != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lastReceived = now
        if firstTime == nil { firstTime = now }
        guard now - (firstTime ?? now) >= 1.1 else { return }
        if best == nil { burstStart = now }
        let score = quality(buffer)
        if score > (best?.quality ?? -.infinity) { best = (score, buffer) }
        guard now-burstStart >= 0.45, let frame = best?.frame else { return }
        best = nil
        let ci = CIImage(cvPixelBuffer: frame)
        if let cg = context.createCGImage(ci, from: ci.extent) {
            self.output?.yield(cg)
        } else { finish(LabError("Couldn’t decode a camera frame.")) }
    }

    /// Favor edges in the central crop while penalizing clipped highlights
    /// and shadows. Cap individual gradients to reduce the effect of noise.
    private func quality(_ frame: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(frame)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        let row = CVPixelBufferGetBytesPerRow(frame)
        let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
        var score = 0
        for y in stride(from: h/5, to: h*4/5, by: 6) {
            for x in stride(from: w/4, to: w*3/4, by: 6) {
                let i = y*row+x*4+1
                let c = Int(base[i])
                let delta = abs(c-Int(base[i+12])) + abs(c-Int(base[i+3*row]))
                score += c < 10 || c > 248 ? -30 : min(65, delta)
            }
        }
        return Double(score)
    }
}
