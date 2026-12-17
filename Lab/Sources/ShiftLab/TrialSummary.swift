import SwiftUI

struct TrialSummary: View {
    let results: [Trial.Result]
    let methods: [Method]
    private let padding: CGFloat = 16
    private let gap: CGFloat = 12

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Guided test").font(.title.weight(.medium))
                        Spacer()
                        Text("Changes from neutral  ·  Positive angles point toward the camera")
                            .foregroundStyle(.secondary)
                    }
                    if let reference = results.first?.median {
                        table(reference, width: proxy.size.width)
                        Text("Head change is relative to the torso. RTMPose uses relative depth. BlazePose infers hips outside the crop.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Too few usable samples for a neutral reference. Try again with both shoulders visible and a little more light.")
                    }
                }
                .frame(width: proxy.size.width, alignment: .leading)
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // Every row gets the same column widths, including missing results.
    // Let long labels wrap vertically without widening the whole table.
    private func table(_ reference: Reading, width: CGFloat) -> some View {
        let available = max(0, width - 2*padding - CGFloat(methods.count+1)*gap)
        let position = floor(available*0.13)
        let cues = floor(available*0.21)
        let methodWidth = (available-position-cues)/CGFloat(max(1, methods.count))
        let attempts = results.reduce(0) { $0 + $1.attempts }
        return VStack(spacing: 10) {
            HStack(alignment: .top, spacing: gap) {
                Text("Position").frame(width: position, alignment: .leading)
                Text("2D / depth cues").frame(width: cues, alignment: .leading)
                ForEach(methods, id: \.self) { method in
                    let usable = results.reduce(0) { $0 + $1.coverage[method, default: 0] }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(method.rawValue)
                        Text("\(usable)/\(attempts) usable frames").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: methodWidth, alignment: .leading)
                }
            }.fontWeight(.semibold)
            ForEach(results, id: \.step) { result in
                Divider()
                let comparison = result.median.map { Comparison($0, vs: reference) }
                HStack(spacing: gap) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(result.step.rawValue).fontWeight(.medium)
                        Text("2D  \(result.accepted)/\(result.attempts)").font(.caption).foregroundStyle(.secondary)
                    }.frame(width: position, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(comparison?.pose ?? "Too few frames")
                        Text(comparison?.fusion ?? "—").foregroundStyle(.secondary)
                    }.frame(width: cues, alignment: .leading)
                    ForEach(methods, id: \.self) { method in
                        VStack(alignment: .leading, spacing: 2) {
                            if let delta = comparison?.changes[method] {
                                Text(String(format: "%@  %+.1f°", delta.torsoLabel, delta.torso)).foregroundStyle(.mint)
                                Text(String(format: "%@  %+.1f°", delta.headLabel, delta.head)).foregroundStyle(.orange)
                            } else if result.step != .neutral && reference.angles[method] == nil {
                                Text("No neutral reference").foregroundStyle(.secondary)
                            } else {
                                Text("Need \(result.minimumSkeletons) frames").foregroundStyle(.secondary)
                            }
                            Text("\(result.coverage[method, default: 0])/\(result.attempts) frames")
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(width: methodWidth, alignment: .leading)
                    }
                }
            }
        }
        .font(.callout).monospacedDigit()
        .padding(padding)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }
}
