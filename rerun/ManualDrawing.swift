import SwiftUI

/// The guide illustrations use the same 100 × 84 drawing area.
struct ManualDrawing: View {
    enum Figure { case upload, analyze, voice, role, rehearse }
    let figure: Figure

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 100, size.height / 84)
            context.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 84 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let pen = Pen(context: context)
            switch figure {
            case .upload:
                pen.box(19, 9, 51, 66)
                pen.script(x: 27, y: 19)
                pen.script(x: 27, y: 43)
                pen.circle(73, 52, radius: 19, fill: .stage)
                pen.line([(73, 62), (73, 42)], color: .paper, width: 2.7)
                pen.line([(64, 51), (73, 42), (82, 51)], color: .paper, width: 2.7)
            case .analyze:
                pen.box(19, 9, 51, 66)
                pen.script(x: 27, y: 19)
                pen.script(x: 27, y: 43)
                pen.line([(72, 57), (89, 74)], width: 7)
                pen.circle(60, 45, radius: 20)
                pen.line([(49, 40), (71, 40)], width: 4)
                pen.line([(49, 48), (68, 48)])
                pen.line([(49, 54), (61, 54)])
            case .voice:
                pen.bubble(x: 6, y: 7, width: 58, height: 35, right: false)
                pen.wave(x: 35, y: 24, size: 1)
                pen.bubble(x: 39, y: 37, width: 55, height: 32, right: true)
                pen.wave(x: 66, y: 53, size: 0.88)
            case .role:
                pen.actor(x: 22, y: 30, scale: 0.7)
                pen.actor(x: 78, y: 30, scale: 0.7)
                pen.actor(x: 50, y: 24, scale: 1.1)
                pen.circle(66, 60, radius: 15, fill: .stage)
                pen.line([(59, 60), (64, 65), (73, 55)], color: .paper, width: 3)
            case .rehearse:
                pen.actor(x: 25, y: 44, scale: 0.92)
                pen.bubble(x: 34, y: 8, width: 58, height: 35, right: false)
                pen.wave(x: 63, y: 25, size: 1)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct Pen {
    let context: GraphicsContext
    let weight: CGFloat = 2.1

    func line(_ points: [(CGFloat, CGFloat)], color: Color = .stage, width: CGFloat? = nil) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        context.stroke(path, with: .color(color), style: StrokeStyle(
            lineWidth: width ?? weight, lineCap: .round, lineJoin: .round
        ))
    }

    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        let rect = CGRect(x: x, y: y, width: width, height: height)
        let path = Path(roundedRect: rect, cornerRadius: 3)
        context.fill(path, with: .color(.paper))
        context.stroke(path, with: .color(.stage), lineWidth: weight)
    }

    func circle(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, fill: Color = .paper) {
        let path = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        context.fill(path, with: .color(fill))
        context.stroke(path, with: .color(.stage), lineWidth: weight)
    }

    func script(x: CGFloat, y: CGFloat) {
        line([(x + 10, y), (x + 23, y)], width: weight * 1.7)
        line([(x, y + 6), (x + 34, y + 6)])
        line([(x, y + 11), (x + 26, y + 11)])
    }

    func wave(x: CGFloat, y: CGFloat, size: CGFloat) {
        for (index, height) in [2, 5, 9, 4, 7, 11, 5, 8, 3].enumerated() {
            let column = x + CGFloat(index - 4) * 4.6 * size
            let span = CGFloat(height) * size
            line([(column, y - span), (column, y + span)], width: weight * 1.45)
        }
    }

    func bubble(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, right: Bool) {
        let radius = height * 0.24
        let bottom = y + height
        let left = x + width * (right ? 0.56 : 0.24)
        let end = left + width * 0.20
        let corners = [
            CGPoint(x: x, y: bottom), CGPoint(x: x, y: y),
            CGPoint(x: x + width, y: y), CGPoint(x: x + width, y: bottom)
        ]
        var path = Path()
        path.move(to: CGPoint(x: left, y: bottom))
        for i in corners.indices {
            path.addArc(tangent1End: corners[i], tangent2End: corners[(i + 1) % 4], radius: radius)
        }
        path.addLine(to: CGPoint(x: end, y: bottom))
        path.addLine(to: CGPoint(x: right ? end : left, y: bottom + height * 0.32))
        path.closeSubpath()
        context.fill(path, with: .color(.paper))
        context.stroke(path, with: .color(.stage), style: StrokeStyle(lineWidth: weight, lineJoin: .round))
    }

    func actor(x: CGFloat, y: CGFloat, scale: CGFloat) {
        let shoulders = CGRect(x: x - 19 * scale, y: y + 8 * scale, width: scale * 38, height: 23 * scale)
        let path = Path(roundedRect: shoulders, cornerRadius: 10 * scale)
        context.fill(path, with: .color(.paper))
        context.stroke(path, with: .color(.stage), lineWidth: weight)
        circle(x, y, radius: 11 * scale)
    }
}
