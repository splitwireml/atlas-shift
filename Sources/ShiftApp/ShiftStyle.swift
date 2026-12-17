import SwiftUI

// Select the property wrapper. The standalone Command Line Tools SDK
// declares a same-named macro without shipping its SwiftUI plugin.
typealias ViewState<Value> = SwiftUI.State<Value>

enum ShiftStyle {
    static let honey = Color(red: 1, green: 0.749, blue: 0.445)
    static let ink = Color(red: 0.18, green: 0.11, blue: 0.045)
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 1, green: 0.749, blue: 0.445, alpha: 1)
        }
        return NSColor(srgbRed: 0.64, green: 0.30, blue: 0.045, alpha: 1)
    })

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds > 0 && seconds < 60 { return "<1 min" }
        let minutes = max(0, Int(seconds / 60))
        if minutes < 60 { return "\(minutes) min" }
        return minutes.isMultiple(of: 60) ? "\(minutes / 60) hr" : "\(minutes / 60)h \(minutes % 60)m"
    }

    static var version: String {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
            return "Development build"
        }
        return "Version \(name) (\(build))"
    }
}

struct ShiftMark: View {
    var body: some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(AngularGradient(colors: [.primary.opacity(0.5), .primary, ShiftStyle.accent],
                                        center: .center, startAngle: .zero, endAngle: .degrees(270)),
                        style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                .rotationEffect(.degrees(90))
            Circle().fill(ShiftStyle.accent).frame(width: 4.5, height: 4.5)
        }
        .frame(width: 17, height: 17)
        .accessibilityHidden(true)
    }
}

struct ShiftButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, plain }
    var kind: Kind = .plain

    func makeBody(configuration: Configuration) -> some View {
        LabelView(configuration: configuration, kind: kind)
    }

    private struct LabelView: View {
        let configuration: Configuration
        let kind: Kind
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @ViewState private var hovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: kind == .primary ? .semibold : .medium))
                .padding(.horizontal, kind == .plain ? 7 : 10)
                .frame(height: kind == .plain ? 28 : 34)
                .foregroundStyle(kind == .primary ? ShiftStyle.ink : Color.primary)
                .background {
                    RoundedRectangle(cornerRadius: kind == .plain ? 7 : 10, style: .continuous)
                        .fill(kind == .primary ? ShiftStyle.honey : .primary.opacity(kind == .secondary ? 0.075 : 0))
                        .overlay {
                            RoundedRectangle(cornerRadius: kind == .plain ? 7 : 10, style: .continuous)
                                .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : hovered ? 0.065 : 0))
                        }
                }
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.48)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}
