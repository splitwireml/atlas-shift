import SwiftUI

struct CanvasView: View {
    let frame: Analysis
    let depth: Bool
    let mirrored: Bool

    var body: some View {
        let source = depth ? frame.map : frame.image
        let area = depth ? frame.body?.subjectCrop ?? frame.image.bounds : frame.image.bounds
        let size = area.size
        if let source {
            Image(decorative: source, scale: 1)
                .resizable().aspectRatio(size.width/size.height, contentMode: .fit)
                .overlay {
                    Canvas { context, drawn in
                        func project(_ p: CGPoint) -> CGPoint {
                            CGPoint(x: drawn.width*(p.x-area.minX)/size.width, y: drawn.height*(p.y-area.minY)/size.height)
                        }
                        func dot(_ p: CGPoint, _ color: Color, _ radius: Double = 4) {
                            let point = project(p)
                            let circle = Path(ellipseIn: CGRect(x: point.x-radius, y: point.y-radius,
                                                                width: radius*2, height: radius*2))
                            context.fill(circle, with: .color(color))
                            context.stroke(circle, with: .color(.black.opacity(0.8)), lineWidth: 1.6)
                        }
                        let points = frame.joints
                        guard points.count >= 7 else { return }
                        if depth {
                            guard let body = frame.body else { return }
                            for point in [body.nose, body.inner(body.left), body.inner(body.right)] {
                                dot(point, .white)
                            }
                            if frame.skeletons[.lifted] != nil {
                                for point in body.chestPatches { dot(point, .white, 3) }
                                for i in [3,4] { dot(body.cheek(points[i].point), .white, 3) }
                            } else {
                                dot(body.chest, .white)
                            }
                        } else {
                            var links = Path()
                            for (i, j) in [(0,1),(0,2),(1,3),(2,4),(5,6)]
                            where min(points[i].score, points[j].score) > 0.27 {
                                links.move(to: project(points[i].point))
                                links.addLine(to: project(points[j].point))
                            }
                            if let body = frame.body {
                                links.move(to: project(body.nose))
                                links.addLine(to: project(body.neckBase))
                            }
                            context.stroke(links, with: .color(.black.opacity(0.65)), lineWidth: 4)
                            context.stroke(links, with: .color(.mint), lineWidth: 2)
                            for joint in points where joint.score > 0.27 { dot(joint.point, .white) }
                        }
                        if let body = frame.body { dot(body.neckBase, .orange, 5) }
                    }
                }
                .clipped()
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}
