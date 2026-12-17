import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class LabSession {
    enum Source { case example, file, camera }
    private var camera: LabCamera?
    private var work: Task<Void, Never>?
    private var recent: [Reading] = []
    private(set) var source = Source.example
    private(set) var frame: Analysis?
    private(set) var reference: Reading?
    private(set) var calibrating: Int?
    private(set) var issue: String?
    private(set) var trial: Trial?
    private(set) var summary: [Trial.Result] = []
    private(set) var loading = false

    private(set) var liveMode = LabMode.compare
    var mode: LabMode { isLive ? liveMode : .compare }

    func selectMode(_ next: LabMode) {
        guard next != liveMode else { return }
        clearReference()
        liveMode = next
        loading = true
        frame = nil
    }

    var rotation = 62.0
    var showDepth = false
    var isLive: Bool { source == .camera }
    var comparison: Comparison? {
        guard let reference, let reading = frame?.reading else { return nil }
        let stable = isLive ? Reading.reference(recent) ?? reading : reading
        // No reading for this frame must mean no verdict, even if earlier
        // frames in the smoothing window had valid depth or 3D estimates.
        return Comparison(Reading(eyes: stable.eyes, shoulders: stable.shoulders,
                                  depth: reading.depth == nil ? nil : stable.depth,
                                  gap: reading.gap == nil ? nil : stable.gap,
                                  angles: stable.angles.filter { reading.angles[$0.key] != nil }), vs: reference)
    }

    func stop() {
        work?.cancel()
        work = nil
        camera?.stop()
        camera = nil
        summary = []
        trial = nil
        source = .example
        loading = false
        frame = nil
        issue = nil
        clearReference()
    }

    func clearReference() {
        calibrating = nil
        recent.removeAll()
        reference = nil
    }

    func beginTrial() {
        clearReference()
        selectMode(liveMode.guidedMode)
        trial = Trial(start: ProcessInfo.processInfo.systemUptime)
    }

    func cancelTrial() {
        trial = nil
        clearReference()
    }

    func setReference() {
        guard let reading = frame?.reading else { return }
        clearReference()
        if isLive { calibrating = 0 }
        else { reference = reading }
    }

    func start() {
        stop()
        loading = true
        source = .camera
        let device = LabCamera()
        camera = device
        work = Task {
            defer { device.stop() }
            do {
                let stream = try await device.frames()
                // Warm only for this live session. Changing to a lighter
                // preview also drops the previous mode’s depth session.
                var analyzer = Analyzer()
                var activeMode = liveMode
                var anchor: SubjectAnchor?
                for try await image in stream {
                    try Task.checkCancellation()
                    let mode = liveMode
                    if mode != activeMode {
                        analyzer = Analyzer()
                        activeMode = mode
                    }
                    let sample = try await analyzer.analyze(image, prior: anchor, mode: mode)
                    try Task.checkCancellation()
                    guard mode == liveMode else { continue }
                    if let body = sample.body, sample.isolated { anchor = SubjectAnchor(body) }
                    loading = false
                    frame = sample
                    if var active = trial {
                        let last = active.step
                        active.receive(sample.reading, at: ProcessInfo.processInfo.systemUptime)
                        if active.step != last {
                            recent.removeAll()
                            reference = active.results.first?.median
                            if reference == nil || active.step == nil {
                                stop()
                                summary = active.results
                                return
                            }
                        }
                        trial = active
                    }
                    if let reading = sample.reading {
                        recent.append(reading)
                        if calibrating != nil {
                            calibrating = recent.count
                            if recent.count == 5 {
                                reference = Reading.reference(recent)
                                calibrating = nil
                                recent.removeAll()
                            }
                        } else if recent.count > 3 { recent.removeFirst() }
                    } else {
                        recent.removeAll()
                        if calibrating != nil { calibrating = 0 }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                issue = error.localizedDescription
            }
        }
    }

    func choosePhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url)
    }

    func load(_ url: URL = sampleURL) {
        let previous = source == .file ? reference : nil
        stop()
        if url != sampleURL {
            source = .file
            reference = previous
        }
        loading = true
        work = Task {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let image = try CGImage.read(url)
                let sample = try await Analyzer().analyze(image)
                try Task.checkCancellation()
                frame = sample
            } catch {
                guard !Task.isCancelled else { return }
                issue = error.localizedDescription
            }
            loading = false
        }
    }
}
