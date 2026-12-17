@preconcurrency import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import os
import ShiftCore
#if SHIFT_SNAPSHOTS
import ShiftPose
import VideoToolbox
#endif

/// Live camera preview frame emitted ONLY while the Settings Camera preview is open.
public struct PreviewFrame: @unchecked Sendable {
    public let cgImage: CGImage
    public let pose: BodyPoseSample?

    public init(cgImage: CGImage, pose: BodyPoseSample?) {
        self.cgImage = cgImage
        self.pose = pose
    }
}

public enum CaptureRuntimeEvent: Equatable, Sendable {
    case started(cameraUID: String)
    case stopped
    case interruptedByOtherApp
    case failed(String)
}

private struct DelegateState: Sendable {
    var intervalSeconds: TimeInterval = 3.0
    var previewEnabled: Bool = false
    var include3D: Bool = false
    var lastSampleUptime: TimeInterval = -1000
    var lastPreviewUptime: TimeInterval = -1000
    var isVisionInFlight: Bool = false
    var latestPose: BodyPoseSample?
}

private final class CaptureOutputDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: DelegateState())
    private let analyzer = VisionPoseAnalyzer()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let onSample: @Sendable (BodyPoseSample) -> Void
    private let onPreview: @Sendable (PreviewFrame) -> Void

    init(
        onSample: @escaping @Sendable (BodyPoseSample) -> Void,
        onPreview: @escaping @Sendable (PreviewFrame) -> Void
    ) {
        self.onSample = onSample
        self.onPreview = onPreview
        super.init()
    }

    func updateConfig(intervalSeconds: TimeInterval? = nil, previewEnabled: Bool? = nil, include3D: Bool? = nil) {
        state.withLock { s in
            if let intervalSeconds { s.intervalSeconds = max(1.0, intervalSeconds) }
            if let previewEnabled { s.previewEnabled = previewEnabled }
            if let include3D { s.include3D = include3D }
        }
    }

    func resetTiming() {
        state.withLock { s in
            s.lastSampleUptime = -1000
            s.lastPreviewUptime = -1000
            s.isVisionInFlight = false
            s.latestPose = nil
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let decision = state.withLock { s -> (runPose: Bool, runPreview: Bool, include3D: Bool, latestPose: BodyPoseSample?) in
            let runPose = !s.isVisionInFlight && (nowUptime - s.lastSampleUptime >= s.intervalSeconds)
            let runPreview = s.previewEnabled && (nowUptime - s.lastPreviewUptime >= 0.12)
            if runPose {
                s.isVisionInFlight = true
                s.lastSampleUptime = nowUptime
            }
            if runPreview {
                s.lastPreviewUptime = nowUptime
            }
            return (runPose, runPreview, s.include3D, s.latestPose)
        }

        guard decision.runPose || decision.runPreview else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            if decision.runPose {
                state.withLock { $0.isVisionInFlight = false }
            }
            return
        }

        if decision.runPreview {
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            if let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) {
                onPreview(PreviewFrame(cgImage: cgImage, pose: decision.latestPose))
            }
        }

        if decision.runPose {
            let box = PixelBufferBox(pixelBuffer)
            let sampleTimestamp = Date().timeIntervalSince1970
            let include3D = decision.include3D
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                defer {
                    self.state.withLock { $0.isVisionInFlight = false }
                }
                if let sample = try? await self.analyzer.analyze(
                    box: box,
                    timestamp: sampleTimestamp,
                    include3D: include3D
                ) {
                    self.state.withLock { $0.latestPose = sample }
                    self.onSample(sample)
                }
            }
        }
    }
}

private final class SingleShotHandle: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<(session: AVCaptureSession?, delegate: SingleShotCaptureDelegate?)>(
        initialState: (nil, nil)
    )

    func store(session: AVCaptureSession, delegate: SingleShotCaptureDelegate) {
        lock.withLock { $0 = (session, delegate) }
    }

    func storeDelegate(_ delegate: SingleShotCaptureDelegate) {
        lock.withLock { $0.delegate = delegate }
    }

    func takeSessionAndClear() -> AVCaptureSession? {
        lock.withLock { state in
            let s = state.session
            state = (nil, nil)
            return s
        }
    }
}

private struct SingleShotState: @unchecked Sendable {
    var frameCount: Int = 0
    var startUptime: TimeInterval
    var continuation: CheckedContinuation<PixelBufferBox?, Never>?
}

/// Captures a single settled frame after brief auto-exposure warmup, then finishes immediately.
private final class SingleShotCaptureDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<SingleShotState>

    init(continuation: CheckedContinuation<PixelBufferBox?, Never>) {
        self.state = OSAllocatedUnfairLock(
            initialState: SingleShotState(
                frameCount: 0,
                startUptime: ProcessInfo.processInfo.systemUptime,
                continuation: continuation
            )
        )
        super.init()
    }

    func finishWithNil() {
        let cont = state.withLock { s -> CheckedContinuation<PixelBufferBox?, Never>? in
            let c = s.continuation
            s.continuation = nil
            return c
        }
        cont?.resume(returning: nil)
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldGrab = state.withLock { s -> Bool in
            guard s.continuation != nil else { return false }
            s.frameCount += 1
            let elapsed = now - s.startUptime
            // Allow ~6 frames or >= 0.45s (with at least 3 frames) for auto-exposure to settle.
            return s.frameCount >= 6 || (s.frameCount >= 3 && elapsed >= 0.45)
        }
        guard shouldGrab, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        let box = PixelBufferBox(pixelBuffer)
        let cont = state.withLock { s -> CheckedContinuation<PixelBufferBox?, Never>? in
            let c = s.continuation
            s.continuation = nil
            return c
        }
        cont?.resume(returning: box)
    }
}

#if SHIFT_SNAPSHOTS
/// Keep CPU work off the camera actor. A stopped or restarted loop discards
/// both the old sample and its numerical reference when the call returns.
private actor SnapshotWorker {

    func process(_ box: PixelBufferBox, state: SnapshotAnalyzer,
                 timestamp: TimeInterval, checkDrift: Bool) throws -> (SnapshotAnalyzer, BodyPoseSample) {
        try Task.checkCancellation()
        return try autoreleasepool {
            var image: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(box.pixelBuffer, options: nil, imageOut: &image) == noErr,
                  let image else { throw CocoaError(.fileReadCorruptFile) }
            var next = state
            let sample = try next.analyze(image, timestamp: timestamp, checkDrift: checkDrift)
            return (next, sample)
        }
    }
}
#endif

/// Manages `AVCaptureSession` on a dedicated serial queue.
/// Supports both momentary single-frame snapshots (camera off >95% of the time)
/// and continuous watching. Frames never leave memory.
public actor CameraCaptureActor {
    public private(set) var isRunning: Bool = false
    public private(set) var isHardwareSessionRunning: Bool = false
    public private(set) var activeCameraUID: String?

    private let sessionQueue = DispatchQueue(label: "com.atlas.shift.camera.session", qos: .utility)
    private let sampleOutputQueue = DispatchQueue(label: "com.atlas.shift.camera.output", qos: .utility)
    private let analyzer = VisionPoseAnalyzer()

    private var session: AVCaptureSession?
    private var delegate: CaptureOutputDelegate?
    private var runtimeErrorObserver: NSObjectProtocol?
    private var snapshotLoopTask: Task<Void, Never>?
    private var checkDrift = false
    #if SHIFT_SNAPSHOTS
    private let snapshotWorker = SnapshotWorker()
    private var snapshotState = SnapshotAnalyzer()
    #endif

    private var currentCameraID: String?
    private var currentIntervalSeconds: TimeInterval = 15.0
    private var currentMode: CameraCaptureMode = .continuous
    private var currentPreviewEnabled: Bool = false
    private var currentInclude3D: Bool = false

    private var sampleContinuation: AsyncStream<BodyPoseSample>.Continuation?
    private var sampleHandler: (@Sendable (BodyPoseSample) -> Void)?
    private var previewHandler: (@Sendable (PreviewFrame) -> Void)?
    private var eventHandler: (@Sendable (CaptureRuntimeEvent) -> Void)?

    public init() {}

    public static func authorizationStatus() -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    public static func requestAccess() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    public func setHandlers(
        onSample: (@Sendable (BodyPoseSample) -> Void)? = nil,
        onPreview: (@Sendable (PreviewFrame) -> Void)? = nil,
        onEvent: (@Sendable (CaptureRuntimeEvent) -> Void)? = nil
    ) {
        self.sampleHandler = onSample
        self.previewHandler = onPreview
        self.eventHandler = onEvent
    }

    public func sampleStream() -> AsyncStream<BodyPoseSample> {
        AsyncStream { continuation in
            self.sampleContinuation = continuation
        }
    }

    public func updateInterval(_ seconds: TimeInterval) {
        currentIntervalSeconds = max(1.0, seconds)
        delegate?.updateConfig(intervalSeconds: currentIntervalSeconds)
    }

    public func setPreviewEnabled(_ enabled: Bool) async {
        guard currentPreviewEnabled != enabled else { return }
        currentPreviewEnabled = enabled
        delegate?.updateConfig(previewEnabled: enabled)

        guard isRunning, currentMode == .momentary else { return }
        let cameraID = currentCameraID
        let interval = currentIntervalSeconds
        let include3D = currentInclude3D
        await restartPipelineForMode(
            cameraID: cameraID,
            intervalSeconds: interval,
            mode: .momentary,
            previewEnabled: enabled,
            include3D: include3D
        )
    }

    public func setInclude3D(_ include3D: Bool) {
        currentInclude3D = include3D
        delegate?.updateConfig(include3D: include3D)
    }

    public func start(
        cameraID: String?,
        intervalSeconds: TimeInterval,
        mode: CameraCaptureMode = .continuous,
        previewEnabled: Bool = false,
        include3D: Bool = false,
        checkDrift: Bool = false
    ) async {
        self.checkDrift = checkDrift
        guard Self.authorizationStatus() == .authorized else {
            eventHandler?(.failed("Camera permission not granted"))
            return
        }

        guard let device = CameraDiscovery.resolveDevice(for: cameraID) else {
            eventHandler?(.failed("No camera available"))
            return
        }

        let targetUID = device.uniqueID
        if isRunning && activeCameraUID == targetUID && currentMode == mode {
            let previewChanged = currentPreviewEnabled != previewEnabled
            currentIntervalSeconds = max(1.0, intervalSeconds)
            currentPreviewEnabled = previewEnabled
            currentInclude3D = include3D
            delegate?.updateConfig(
                intervalSeconds: currentIntervalSeconds,
                previewEnabled: previewEnabled,
                include3D: include3D
            )
            if previewChanged && mode == .momentary {
                await restartPipelineForMode(
                    cameraID: cameraID,
                    intervalSeconds: currentIntervalSeconds,
                    mode: mode,
                    previewEnabled: previewEnabled,
                    include3D: include3D
                )
            }
            return
        }

        if isRunning {
            await stop()
        }

        currentCameraID = cameraID
        currentIntervalSeconds = max(1.0, intervalSeconds)
        currentMode = mode
        currentPreviewEnabled = previewEnabled
        currentInclude3D = include3D

        await restartPipelineForMode(
            cameraID: cameraID,
            intervalSeconds: currentIntervalSeconds,
            mode: mode,
            previewEnabled: previewEnabled,
            include3D: include3D
        )
    }

    public func stop() async {
        snapshotLoopTask?.cancel()
        snapshotLoopTask = nil
        #if SHIFT_SNAPSHOTS
        snapshotState?.reset()
        #endif
        await stopContinuousSessionOnly()
        isRunning = false
        activeCameraUID = nil
        eventHandler?(.stopped)
    }

    private func restartPipelineForMode(
        cameraID: String?,
        intervalSeconds: TimeInterval,
        mode: CameraCaptureMode,
        previewEnabled: Bool,
        include3D: Bool
    ) async {
        snapshotLoopTask?.cancel()
        snapshotLoopTask = nil
        #if SHIFT_SNAPSHOTS
        snapshotState?.reset()
        #endif
        await stopContinuousSessionOnly()

        guard let device = CameraDiscovery.resolveDevice(for: cameraID) else {
            isRunning = false
            activeCameraUID = nil
            eventHandler?(.failed("No camera available"))
            return
        }

        let deviceUID = device.uniqueID
        if mode == .continuous || previewEnabled {
            await startContinuousSession(
                device: device,
                intervalSeconds: mode == .continuous ? intervalSeconds : 3.0,
                previewEnabled: previewEnabled,
                include3D: include3D
            )
        } else {
            isRunning = true
            activeCameraUID = deviceUID
            eventHandler?(.started(cameraUID: deviceUID))
            startSnapshotLoop(cameraID: cameraID, deviceUID: deviceUID)
        }
    }

    private func startContinuousSession(
        device: AVCaptureDevice,
        intervalSeconds: TimeInterval,
        previewEnabled: Bool,
        include3D: Bool
    ) async {
        let outputDelegate = CaptureOutputDelegate(
            onSample: { [weak self] sample in
                Task { await self?.deliverSample(sample) }
            },
            onPreview: { [weak self] frame in
                Task { await self?.deliverPreview(frame) }
            }
        )
        outputDelegate.updateConfig(
            intervalSeconds: intervalSeconds,
            previewEnabled: previewEnabled,
            include3D: include3D
        )
        self.delegate = outputDelegate

        let queue = sampleOutputQueue
        let deviceUID = device.uniqueID

        let setupResult: Result<AVCaptureSession, Error> = await withCheckedContinuation { continuation in
            sessionQueue.async {
                do {
                    let captureSession = try Self.configureSession(
                        device: device,
                        delegate: outputDelegate,
                        queue: queue
                    )
                    captureSession.startRunning()
                    continuation.resume(returning: .success(captureSession))
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
        }

        switch setupResult {
        case .success(let runningSession):
            self.session = runningSession
            self.isRunning = true
            self.isHardwareSessionRunning = true
            self.activeCameraUID = deviceUID
            installRuntimeObserver(for: runningSession)
            eventHandler?(.started(cameraUID: deviceUID))
        case .failure(let error):
            self.session = nil
            self.delegate = nil
            self.isRunning = false
            self.isHardwareSessionRunning = false
            self.activeCameraUID = nil
            eventHandler?(.failed(error.localizedDescription))
        }
    }

    private func stopContinuousSessionOnly() async {
        removeRuntimeObserver()
        delegate?.resetTiming()
        delegate = nil
        let existingSession = session
        session = nil
        isHardwareSessionRunning = false

        if let existingSession {
            await withCheckedContinuation { continuation in
                sessionQueue.async {
                    if existingSession.isRunning {
                        existingSession.stopRunning()
                    }
                    continuation.resume()
                }
            }
        }
    }

    private func startSnapshotLoop(cameraID: String?, deviceUID: String) {
        snapshotLoopTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let busy = CameraBusyMonitor.isOtherAppUsingCamera(
                    shiftSessionActive: false,
                    activeCameraUID: nil
                )
                if busy {
                    await self.handleMomentaryInterruption()
                    return
                }

                await self.captureSingleSnapshot(cameraID: cameraID, expectedUID: deviceUID)

                if Task.isCancelled { break }
                let sleepSeconds = await self.currentIntervalSeconds
                try? await Task.sleep(for: .seconds(max(5.0, sleepSeconds)))
            }
        }
    }

    private func captureSingleSnapshot(cameraID: String?, expectedUID: String) async {
        guard !Task.isCancelled, isRunning, currentMode == .momentary, !currentPreviewEnabled else {
            return
        }
        guard let device = CameraDiscovery.resolveDevice(for: cameraID ?? expectedUID) else {
            return
        }

        isHardwareSessionRunning = true
        let queue = sampleOutputQueue
        let sQueue = sessionQueue

        let handle = SingleShotHandle()

        let frameBox: PixelBufferBox? = await withCheckedContinuation { continuation in
            let shotDelegate = SingleShotCaptureDelegate(continuation: continuation)
            handle.storeDelegate(shotDelegate)

            sQueue.async {
                do {
                    let captureSession = try Self.configureSession(
                        device: device,
                        delegate: shotDelegate,
                        queue: queue
                    )
                    handle.store(session: captureSession, delegate: shotDelegate)
                    captureSession.startRunning()

                    // Safety timeout if camera fails to deliver frames within 4 seconds.
                    sQueue.asyncAfter(deadline: .now() + 4.0) {
                        shotDelegate.finishWithNil()
                    }
                } catch {
                    shotDelegate.finishWithNil()
                }
            }
        }

        // Immediately stop hardware capture so the green camera LED goes off right away.
        await withCheckedContinuation { continuation in
            sQueue.async {
                let sessionToStop = handle.takeSessionAndClear()
                if let sessionToStop, sessionToStop.isRunning {
                    sessionToStop.stopRunning()
                }
                continuation.resume()
            }
        }
        isHardwareSessionRunning = false

        guard let frameBox, !Task.isCancelled else { return }
        let include3D = currentInclude3D
        let timestamp = Date().timeIntervalSince1970
        #if SHIFT_SNAPSHOTS
        if !include3D, let state = snapshotState {
            do {
                let (updated, sample) = try await snapshotWorker.process(
                    frameBox, state: state, timestamp: timestamp, checkDrift: checkDrift)
                guard !Task.isCancelled else { return }
                snapshotState = updated
                deliverSample(sample)
                return
            } catch is CancellationError { return }
            catch {
                // Missing or damaged model. Do not fall back on an ambiguous
                // detection, which is returned as an ordinary empty sample.
                guard !Task.isCancelled else { return }
                snapshotState = nil
            }
        }
        #endif
        if let sample = try? await analyzer.analyze(box: frameBox, timestamp: timestamp, include3D: include3D),
           !Task.isCancelled {
            deliverSample(sample)
        }
    }

    #if SHIFT_SNAPSHOTS
    /// Run the same snapshot worker on the diagnostic target's bundled image.
    package func checkSnapshot(_ image: CGImage, timestamp: TimeInterval,
                               drift: Bool) async throws -> (sample: BodyPoseSample, depthChecks: Int) {
        var raw: CVPixelBuffer?
        guard let state = snapshotState,
              CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, nil, &raw) == kCVReturnSuccess,
              let buffer = raw else { throw CocoaError(.fileReadUnknown) }
        CVPixelBufferLockBaseAddress(buffer, [])
        do {
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 640, height: 480,
                    bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                        CGImageAlphaInfo.noneSkipFirst.rawValue) else { throw CocoaError(.fileReadUnknown) }
            ctx.setFillColor(gray: 0.47, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
            ctx.draw(image, in: CGRect(x: 108, y: 0, width: 480, height: 480))
        }
        let (next, sample) = try await snapshotWorker.process(PixelBufferBox(buffer), state: state,
                                                              timestamp: timestamp, checkDrift: drift)
        snapshotState = next
        return (sample, next.depthChecks)
    }
    #endif

    private static func configureSession(
        device: AVCaptureDevice,
        delegate: AVCaptureVideoDataOutputSampleBufferDelegate,
        queue: DispatchQueue
    ) throws -> AVCaptureSession {
        let captureSession = AVCaptureSession()
        captureSession.beginConfiguration()

        if captureSession.canSetSessionPreset(.vga640x480) {
            captureSession.sessionPreset = .vga640x480
        } else if captureSession.canSetSessionPreset(.low) {
            captureSession.sessionPreset = .low
        }

        let input = try AVCaptureDeviceInput(device: device)
        guard captureSession.canAddInput(input) else {
            throw NSError(
                domain: "com.atlas.shift.capture",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Cannot attach camera input"]
            )
        }
        captureSession.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        output.setSampleBufferDelegate(delegate, queue: queue)
        guard captureSession.canAddOutput(output) else {
            throw NSError(
                domain: "com.atlas.shift.capture",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Cannot attach video output"]
            )
        }
        captureSession.addOutput(output)
        captureSession.commitConfiguration()
        return captureSession
    }

    private func deliverSample(_ sample: BodyPoseSample) {
        sampleContinuation?.yield(sample)
        sampleHandler?(sample)
    }

    private func deliverPreview(_ frame: PreviewFrame) {
        previewHandler?(frame)
    }

    private func installRuntimeObserver(for captureSession: AVCaptureSession) {
        removeRuntimeObserver()
        runtimeErrorObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: captureSession,
            queue: nil
        ) { [weak self] _ in
            Task { await self?.handleRuntimeInterruption() }
        }
    }

    private func removeRuntimeObserver() {
        if let observer = runtimeErrorObserver {
            NotificationCenter.default.removeObserver(observer)
            runtimeErrorObserver = nil
        }
    }

    private func handleRuntimeInterruption() async {
        await stop()
        eventHandler?(.interruptedByOtherApp)
    }

    private func handleMomentaryInterruption() async {
        await stop()
        eventHandler?(.interruptedByOtherApp)
    }
}
