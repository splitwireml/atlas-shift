import SwiftUI

struct Dashboard: View {
    let session: LabSession
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 16) {
            topBar
            if let frame = session.frame {
                if session.mode != .depth {
                    comparisonView(frame)
                } else {
                    HStack(spacing: 16) {
                        monitor(frame, depth: false)
                        monitor(frame, depth: true)
                    }.frame(minHeight: 190, maxHeight: .infinity)
                }
                HStack {
                    Image(systemName: frame.reading == nil ? "viewfinder" : "scope")
                        .foregroundStyle(frame.reading == nil ? Color.orange : Color.mint)
                    Text(frame.guidance)
                    Spacer()
                    Circle().fill(.orange).frame(width: 9, height: 9)
                    Text("Neck base (est.)")
                        .help("2D shoulder midpoint or 3D shoulder center. This is an estimate, not a measured vertebra.")
                    Divider().frame(height: 12)
                    Label("Light \(frame.light)%", systemImage: "sun.max")
                        .help("Mean brightness of the central crop before correction")
                    Divider().frame(height: 12)
                    Text(frame.vision2D.map { $0 ? "Vision 2D tracked" : "Vision 2D missed" } ?? "Vision 2D error")
                        .help("Requires nose and both shoulders at 0.35 confidence or higher")
                }
                .font(.callout).foregroundStyle(.secondary)
                referenceBar
                results(frame)
            } else if !session.summary.isEmpty {
                TrialSummary(results: session.summary, methods: session.liveMode.methods)
            } else if session.loading {
                Spacer()
                ProgressView(session.isLive ? "Waiting for a clear frame…" : "Running the models locally…")
                Spacer()
            } else {
                ContentUnavailableView(session.issue == nil ? "Camera off" : "Couldn’t analyze this view",
                                       systemImage: "video.slash",
                                       description: Text(session.issue ?? "Start the camera, open a photo or try the sample."))
            }
            HStack {
                Label("On device · No frames saved", systemImage: "lock")
                Spacer()
                Text("Experimental estimates · Fixed camera and framing recommended")
            }
            .foregroundStyle(.secondary).font(.caption)
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .frame(minWidth: 925, idealWidth: 1070, minHeight: 652, idealHeight: 735)
        .background(Color(red: 0.08, green: 0.09, blue: 0.105))
        .preferredColorScheme(.dark)
        .onAppear { session.load() }
        .onDisappear { session.stop() }
        .onChange(of: phase) { _, phase in
            if phase == .background && session.isLive { session.stop() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in
            if session.isLive { session.stop() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            if session.isLive { session.stop() }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "viewfinder.circle.fill").font(.largeTitle).foregroundStyle(.mint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Shift Lab").font(.title2.weight(.semibold))
                Text(sourceName).foregroundStyle(.secondary).font(.callout)
            }
            Spacer()
            if session.isLive && session.trial == nil {
                Picker("Preview", selection: Binding(get: { session.mode }, set: session.selectMode)) {
                    ForEach(LabMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }.labelsHidden().fixedSize()
                    .disabled(session.calibrating != nil || session.reference != nil)
                    .help("RTMPose + BlazePose skips Apple 3D in both preview and guided tests. The other modes run all three during guided tests.")
                Button("Guided test · 40s", systemImage: "timer") { session.beginTrial() }
                    .disabled(session.frame == nil)
                    .help("Compare five positions with \(session.mode.guidedMode.methods.count) methods. The camera stops at the end.")
            }
            if !session.isLive {
                if session.source != .example || session.frame == nil && !session.loading {
                    Button("Sample") { session.load() }
                }
                Button("Open photo…", systemImage: "photo") { session.choosePhoto() }
                    .keyboardShortcut("o")
            }
            Button(session.isLive ? "Stop camera" : "Start camera",
                   systemImage: session.isLive ? "stop.fill" : "video.fill") {
                if session.isLive { session.stop() } else { session.start() }
            }
            .buttonStyle(.borderedProminent).tint(session.isLive ? Color.red : Color.teal)
            .keyboardShortcut("k")
        }
        .controlSize(.large)
    }

    private var sourceName: String {
        if session.isLive { return "Built-in camera · Live" }
        if session.source == .file { return "Local photo · Camera off" }
        if session.frame == nil && !session.loading { return "Camera off" }
        return "Sample photo · NASA · Camera off"
    }

    private func comparisonView(_ frame: Analysis) -> some View {
        @Bindable var session = session
        let changes = session.comparison?.changes
        return VStack(spacing: 12) {
            HStack(spacing: 14) {
                let hasDepth = session.mode.methods.contains(.lifted)
                monitor(frame, depth: hasDepth && session.showDepth, selectable: hasDepth)
                ForEach(session.mode.methods, id: \.self) { method in
                    SkeletonView(method: method, skeleton: frame.skeletons[method],
                                 milliseconds: frame.times[method], rotation: session.rotation,
                                 comparing: session.reference != nil, change: changes?[method])
                }
            }.frame(minHeight: 232, maxHeight: .infinity)
            HStack(spacing: 10) {
                Text(session.reference == nil ? "Estimates · Set a reference to compare changes" :
                        "Change from neutral · Positive means toward the camera")
                Spacer()
                Button("Front") { session.rotation = 0 }.buttonStyle(.link)
                Slider(value: $session.rotation, in: 0...90)
                    .accessibilityLabel("Rotate skeletons").frame(width: 135)
                Button("Side") { session.rotation = 90 }.buttonStyle(.link)
                Text("Camera →").opacity(session.rotation > 45 ? 1 : 0)
            }.controlSize(.small).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func monitor(_ frame: Analysis, depth: Bool, selectable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if selectable {
                Picker("Preview", selection: Binding(get: { session.showDepth }, set: { session.showDepth = $0 })) {
                    Text("Image").tag(false)
                    Text("Depth").tag(true)
                }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
                    .help("Subject depth runs from indigo (far) to yellow (near).")
            } else {
                Text(depth ? "Subject depth · Indigo to yellow" : "Upper body · RTMPose-S")
                    .font(.headline).foregroundStyle(.secondary)
            }
            if depth && frame.map == nil {
                Label("Waiting for a clear subject", systemImage: "person.crop.rectangle.dashed")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 12))
            } else {
                CanvasView(frame: frame, depth: depth, mirrored: session.isLive)
            }
        }.frame(maxWidth: .infinity)
    }

    private var referenceBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if let trial = session.trial, let step = trial.step {
                    Text(step.instruction).font(.headline)
                    Text(trial.progress).monospacedDigit().foregroundStyle(.mint)
                } else if let count = session.calibrating {
                    Text("Hold still · \(count) of 5 samples").fontWeight(.semibold)
                    Text("Keep your eyes and both shoulders in view.").foregroundStyle(.secondary)
                } else if session.reference != nil {
                    Text("Comparing with your reference").fontWeight(.semibold)
                    Text(session.isLive ? "Try leaning back, then slide the chair back while sitting upright." :
                             "Open a second photo from the same camera position.").foregroundStyle(.secondary)
                } else {
                    Text("Set your neutral position").fontWeight(.semibold)
                    Text(session.isLive ? "Sit comfortably and look at the screen for five samples." :
                          "Start the camera or open a photo to compare changes.").foregroundStyle(.secondary)
                }
            }
            Spacer()
            if session.trial != nil {
                Button("Back to live") { session.cancelTrial() }
            } else {
                if session.reference != nil || session.calibrating != nil {
                    Button("Reset") { session.clearReference() }
                }
                Button("Set reference", systemImage: "scope") { session.setReference() }
                    .controlSize(.large)
                    .keyboardShortcut("r")
                    .disabled(session.calibrating != nil || session.frame?.reading == nil || session.source == .example)
            }
        }
        .padding(14).background(.mint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
    }

    private func results(_ frame: Analysis) -> some View {
        let r = frame.reading
        let c = session.comparison
        let fallback = r == nil ? "Waiting for pose" : "Ready"
        return VStack(spacing: 0) {
            resultRow("2D pose", "figure.stand", c?.pose ?? fallback,
                      scaleText(r, c), frame.poseMS)
            if session.mode != .blaze {
                Divider()
                resultRow("Pose + depth", "square.3.layers.3d",
                          c?.fusion ?? (r?.depth == nil && r?.gap == nil ? "Depth unavailable" : fallback),
                          depthText(r, c), frame.depthMS)
            }
        }
    }

    private func resultRow(_ title: String, _ icon: String, _ verdict: String, _ detail: String, _ ms: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.mint).frame(width: 20)
            Text(title).fontWeight(.medium).frame(width: 110, alignment: .leading)
            Text(verdict).fontWeight(.semibold).frame(width: 177, alignment: .leading)
            Text(detail).monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Text(ms == 0 ? "—" : "\(ms) ms").monospacedDigit().foregroundStyle(.secondary)
                .help("Model stage time, excluding capture and shared preprocessing. The depth row also appears in the RTMPose + depth reconstruction time.")
        }.frame(height: 40)
    }

    private func scaleText(_ r: Reading?, _ c: Comparison?) -> String {
        if let c { return String(format: "Eye spacing %+.1f%%   ·   Shoulders %+.1f%%", c.eyeChange*100, c.shoulderChange*100) }
        guard let r else { return "Eyes and shoulders required" }
        return String(format: "Eye spacing %.1f%%   ·   Shoulders %.1f%% of width", r.eyes*100, r.shoulders*100)
    }

    private func depthText(_ r: Reading?, _ c: Comparison?) -> String {
        if let h = c?.headDelta, let s = c?.shoulderDelta {
            return String(format: "Head Δ %+.2f   ·   Shoulders Δ %+.2f vs chest", h, s)
        }
        if let gap = c?.gapDelta { return String(format: "Head vs shoulders Δ %+.2f   ·   No torso estimate", gap) }
        if c != nil { return "No comparable regions" }
        if r?.depth != nil { return "Depth Anything V2 Small · Chest visible" }
        return r?.gap == nil ? "No reliable depth reference" : "Head and shoulders only"
    }
}
