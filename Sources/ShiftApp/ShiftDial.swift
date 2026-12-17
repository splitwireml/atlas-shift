import SwiftUI

/// Mirrors the menu bar progress arc. The seated figure is a static illustration.
struct ShiftDial: View {
    let progress: Double
    let symbol: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [ShiftStyle.honey.opacity(0.17), ShiftStyle.honey.opacity(0.025)],
                                         center: .top, startRadius: 2, endRadius: 105))
            Circle().stroke(Color.primary.opacity(0.09), lineWidth: 5)
            Circle().trim(from: 0, to: progress)
                .stroke(AngularGradient(colors: [ShiftStyle.honey, ShiftStyle.accent], center: .center,
                                        startAngle: .zero, endAngle: .degrees(360 * max(0.01, progress))),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: progress)
            ForEach(0..<30, id: \.self) { index in
                let major = index.isMultiple(of: 5)
                Capsule().fill(Color.primary.opacity(major ? 0.5 : 0.19))
                    .frame(width: major ? 1.5 : 1, height: major ? 5 : 3)
                    .offset(y: major ? -40 : -41)
                    .rotationEffect(.degrees(Double(index) * 12))
            }
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 27, weight: .medium))
                    .foregroundStyle(ShiftStyle.accent)
            } else {
                Canvas { context, _ in
                    // Chair, head, spine and legs, then the forearm and laptop.
                    var seat = Path()
                    seat.move(to: CGPoint(x: 5, y: 22))
                    seat.addLine(to: CGPoint(x: 7, y: 40))
                    seat.addQuadCurve(to: CGPoint(x: 12, y: 45), control: CGPoint(x: 7, y: 45))
                    seat.addLine(to: CGPoint(x: 30, y: 45))
                    seat.move(to: CGPoint(x: 18, y: 45))
                    seat.addLine(to: CGPoint(x: 18, y: 54))
                    context.stroke(seat, with: .color(.secondary), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    context.fill(Path(ellipseIn: CGRect(x: 14, y: 2, width: 12, height: 12)), with: .color(.primary))
                    var body = Path()
                    body.move(to: CGPoint(x: 18, y: 20))
                    body.addQuadCurve(to: CGPoint(x: 17, y: 35), control: CGPoint(x: 15, y: 30))
                    body.addQuadCurve(to: CGPoint(x: 22, y: 38), control: CGPoint(x: 17, y: 38))
                    body.addLine(to: CGPoint(x: 34, y: 38))
                    body.addLine(to: CGPoint(x: 37, y: 52))
                    context.stroke(body, with: .color(.primary), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    var arm = Path()
                    arm.move(to: CGPoint(x: 19, y: 21))
                    arm.addLine(to: CGPoint(x: 27, y: 29))
                    arm.addLine(to: CGPoint(x: 35, y: 29))
                    context.stroke(arm, with: .color(.primary), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    var laptop = Path()
                    laptop.move(to: CGPoint(x: 33, y: 33))
                    laptop.addLine(to: CGPoint(x: 48, y: 33))
                    laptop.addLine(to: CGPoint(x: 53, y: 16))
                    context.stroke(laptop, with: .color(ShiftStyle.accent), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                }.frame(width: 56, height: 56)
            }
        }
        .frame(width: 100, height: 100)
        .padding(3)
        .accessibilityHidden(true)
    }
}
