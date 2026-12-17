import SwiftUI
import simd

struct SkeletonView: View {
    let method: Method
    let skeleton: Skeleton?
    let milliseconds: Int?
    let rotation: Double
    let comparing: Bool
    let change: Angles?

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(method.rawValue).font(.headline)
                Spacer(minLength: 2)
                if let milliseconds {
                    Text("\(milliseconds) ms").font(.caption).foregroundStyle(.secondary)
                        .monospacedDigit().help("Extra time after subject isolation. RTMPose is shared by all methods.")
                }
            }
            VStack(spacing: 6) {
                if let skeleton {
                    drawing(skeleton)
                    if comparing {
                        if let change {
                            angleRow(change.torsoLabel, change.torso, .mint)
                            angleRow(change.headLabel, change.head, .orange)
                        } else {
                            Text("No comparable reference").foregroundStyle(.secondary).font(.caption)
                                .frame(height: 36)
                        }
                    } else {
                        angleRow("Torso", skeleton.tilt, .mint)
                        angleRow("Head vs torso", skeleton.headAngle, .orange)
                    }
                } else {
                    Text(method == .lifted ? "Need both ears, shoulders and upper chest" : "No reliable 3D pose")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Text(method.detail).font(.caption).foregroundStyle(.secondary)
                    .help(method == .lifted ? "Z uses relative depth with an assumed scale. Compare changes from neutral." :
                            method == .blaze ? "One MediaPipe model estimates all joints, including hips outside the crop." :
                            "Vision infers the spine and head from the masked upper body.")
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 12))
        }.frame(maxWidth: .infinity)
    }

    private func angleRow(_ title: String, _ value: Double, _ color: Color) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 3)
            Text(String(format: comparing ? "Δ %+.1f°" : "%+.1f°", value)).monospacedDigit().foregroundStyle(color)
        }.font(.callout.weight(.medium))
    }

    private func drawing(_ s: Skeleton) -> some View {
        let angle = rotation*Double.pi/180
        return Canvas { context, size in
            let joints = [s.head, s.neck, s.left, s.right, s.spine, s.crown, s.nose].compactMap { $0 }
            let top = joints.map(\.y).max() ?? s.head.y
            let bottom = joints.map(\.y).min() ?? s.spine.y
            let width = max(0.18, joints.map { hypot($0.x, $0.z) }.max() ?? 0)
            // Keep the neck pivot at the same height in all three panels.
            let scale = min((size.height/2-10)/max(top, -bottom), (size.width-20)/(2*width))
            func project(_ p: Skeleton.Point) -> CGPoint {
                CGPoint(x: size.width/2 + (cos(angle)*p.x + sin(angle)*p.z)*scale,
                        y: size.height/2 - p.y*scale)
            }
            func line(_ a: Skeleton.Point, _ b: Skeleton.Point, color: Color, dashed: Bool = false) {
                var path = Path()
                path.move(to: project(a))
                path.addLine(to: project(b))
                context.stroke(path, with: .color(color),
                               style: StrokeStyle(lineWidth: dashed ? 1.5 : 3, lineCap: .round,
                                                  dash: dashed ? [4,4] : []))
            }
            func joint(_ point: Skeleton.Point, radius: Double, color: Color) {
                let center = project(point)
                let circle = Path(ellipseIn: CGRect(x: center.x-radius, y: center.y-radius,
                                                    width: radius*2, height: radius*2))
                context.fill(circle, with: .color(color))
                context.stroke(circle, with: .color(.black.opacity(0.7)), lineWidth: 1.4)
            }

            // Project the torso axis past the neck to show departures from it.
            let extensionPoint = -s.spine * (top / -s.spine.y)
            line(s.neck, extensionPoint, color: .white.opacity(0.55), dashed: true)
            line(s.spine, s.neck, color: .mint)
            line(s.neck, s.left, color: .mint.opacity(0.45))
            line(s.neck, s.right, color: .mint)
            line(s.neck, s.head, color: .orange)
            if let tip = s.crown ?? s.nose {
                line(s.head, tip, color: .orange.opacity(0.7))
                joint(tip, radius: 3.5, color: .white)
            }
            for p in [s.left, s.right, s.spine] { joint(p, radius: 4, color: .white) }
            joint(s.head, radius: 6, color: .white)
            joint(s.neck, radius: 5.5, color: .orange)
        }
        .clipped()
        .help("Orange marks the estimated neck base and the head. The dashed line extends the torso axis.")
    }
}
