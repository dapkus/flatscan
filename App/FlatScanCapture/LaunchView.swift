// What shows while the app starts. The system's launch screen can only hold a
// still picture in the middle of the screen (project.yml, UILaunchScreen).
// This view takes over from it: it draws the same scene itself, over the whole
// screen, and moves it. The still fades out over the drawn one, so the change
// is not seen.
//
// The scene: a folded sheet in space, read by a line of light from a small
// hovering robot (the app), and the same sheet flat on the plane below, among
// the plane's own people. The line finishes its pass, then the sheet settles
// flat onto the plane. After Edwin Abbott's Flatland (1884), whose line is
// under it. docs/art/make_launch.py draws the still from the same numbers.

import SwiftUI

struct LaunchView: View {
    /// How long the scene plays before the app shows, seconds.
    static let playSeconds = 2.6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var start = Date()
    @State private var drawnShown = false

    /// The phone is held sideways (on an iPhone, a compact height).
    private var sideways: Bool { heightClass == .compact }

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            if reduceMotion {
                Canvas { context, size in
                    LaunchDrawing(size: size, time: 0).draw(in: &context)
                }
            } else {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        LaunchDrawing(size: size, time: timeline.date.timeIntervalSince(start)).draw(in: &context)
                    }
                }
            }
            // The system's still, on top until the drawn scene is up.
            Image("Launch")
                .opacity(drawnShown ? 0 : 1)
        }
        .ignoresSafeArea()
        // The name and what the app is for, in the sky above the scene;
        // sideways, where the sky is low, in its top corner beside it.
        .overlay(alignment: sideways ? .topLeading : .top) {
            VStack(alignment: sideways ? .leading : .center, spacing: 6) {
                Text("FlatScan")
                    .font(.system(size: 40, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                Text("Folded paper, scanned flat.")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .opacity(drawnShown ? 1 : 0)
            .padding(.top, sideways ? 28 : 84)
            .padding(.leading, sideways ? 72 : 0)
        }
        // Flatland's line, and who made this; sideways, in the bottom corner
        // across from the name.
        .overlay(alignment: sideways ? .bottomTrailing : .bottom) {
            VStack(alignment: sideways ? .trailing : .center, spacing: 10) {
                Text("Upward, not Northward.")
                    .font(.footnote.italic())
                    .fontDesign(.serif)
                    .foregroundStyle(.white.opacity(0.6))
                Text("Built by Pete Dapkus and Claude")
                    .font(.caption2)
                    .tracking(0.6)
                    .foregroundStyle(.white.opacity(0.45))
            }
            .opacity(drawnShown ? 1 : 0)
            .padding(.bottom, sideways ? 24 : 44)
            .padding(.trailing, sideways ? 72 : 0)
        }
        .onAppear {
            start = Date()
            withAnimation(.easeOut(duration: 0.35)) { drawnShown = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("FlatScan. Folded paper, scanned flat. Built by Pete Dapkus and Claude.")
    }
}

/// One frame of the launch scene. Lengths on the plane are in squares of the
/// grid; `project` turns them into points on the screen.
private struct LaunchDrawing {
    let size: CGSize
    /// Seconds since the scene began.
    let time: Double

    private static let background = Color(red: 0.047, green: 0.071, blue: 0.125)
    private static let ink = Color(red: 0.91, green: 0.925, blue: 0.957)
    private static let dim = Color(red: 0.365, green: 0.42, blue: 0.541)
    private static let faint = Color(red: 0.153, green: 0.196, blue: 0.298)
    private static let accent = Color(red: 0.949, green: 0.706, blue: 0.255)
    private static let hot = Color(red: 1, green: 0.953, blue: 0.839)

    /// Points to one grid square.
    private let unit = 16.0
    private let sheetWidth = 5.0
    private let sheetHeight = 6.6
    private let across = 8
    private let down = 10

    private var centreX: Double { Double(size.width) / 2 }
    /// The plane's origin sits a little below the middle of the screen.
    private var centreY: Double { Double(size.height) / 2 + 56 }

    private static func ease(_ t: Double) -> Double {
        let c = min(max(t, 0), 1)
        return c * c * (3 - 2 * c)
    }

    /// How far down the sheet the line has read, 0 to 1. The still shows 0.6.
    private var read: Double { 0.6 + 0.4 * LaunchDrawing.ease(time / 0.9) }
    /// How flat the sheet has settled, 0 (folded, aloft) to 1 (on the plane).
    private var settled: Double { LaunchDrawing.ease((time - 1.0) / 0.9) }

    private func project(_ x: Double, _ y: Double, _ z: Double = 0) -> CGPoint {
        CGPoint(x: centreX + (x - y) * 0.8660254 * unit,
                y: centreY + (x + y) * 0.5 * unit - z * unit)
    }

    /// Where a spot on the sheet (u across, v down, each 0 to 1) lies flat.
    private func flat(_ u: Double, _ v: Double) -> (x: Double, y: Double) {
        (-sheetWidth / 2 + u * sheetWidth, -sheetHeight / 2 + v * sheetHeight)
    }

    /// Height of the sheet there: a letter folded in thirds and opened, with
    /// a few puckers, sinking to the plane as it settles.
    private func height(_ u: Double, _ v: Double) -> Double {
        let fold = abs((v * 3).truncatingRemainder(dividingBy: 2) - 1)
        let pucker = 0.16 * sin(u * 7 + v * 3) + 0.10 * sin(u * 13 - v * 9)
        return (5.75 + 0.95 * fold + pucker) * (1 - settled)
    }

    private func onSheet(_ u: Double, _ v: Double, lift: Double = 0) -> CGPoint {
        let p = flat(u, v)
        return project(p.x, p.y, height(u, v) + lift * (1 - settled))
    }

    private func onPlane(_ u: Double, _ v: Double) -> CGPoint {
        let p = flat(u, v)
        return project(p.x, p.y)
    }

    private func closed(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }

    private func line(_ a: CGPoint, _ b: CGPoint) -> Path {
        var path = Path()
        path.move(to: a)
        path.addLine(to: b)
        return path
    }

    private func dot(_ centre: CGPoint, _ radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: Double(centre.x) - radius, y: Double(centre.y) - radius,
                               width: radius * 2, height: radius * 2))
    }

    func draw(in context: inout GraphicsContext) {
        drawStars(in: &context)
        drawGrid(in: &context)
        drawPage(in: &context)
        drawCitizens(in: &context)
        drawSheet(in: &context)
        if settled < 1 { drawLaser(in: &context) }
        drawDimensions(in: &context)
        drawRobot(in: &context)
    }

    /// The same stars every time: a fixed sequence of numbers places them.
    private func drawStars(in context: inout GraphicsContext) {
        var seed: UInt64 = 20261214
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) % 10_000) / 10_000
        }
        let floor = max(centreY - 170, 40)
        for _ in 0..<70 {
            let x = next() * Double(size.width)
            let y = next() * floor
            let radius = 0.5 + next() * 0.7
            let phase = next() * 6.28
            let twinkle = 0.3 + 0.4 * (0.5 + 0.5 * sin(time * 2.2 + phase))
            context.fill(dot(CGPoint(x: x, y: y), radius), with: .color(LaunchDrawing.ink.opacity(twinkle)))
        }
    }

    /// The plane: a grid that thins toward its rim and fades into the sky.
    private func drawGrid(in context: inout GraphicsContext) {
        let reach = 20
        let shading = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [LaunchDrawing.faint.opacity(0), LaunchDrawing.faint]),
            startPoint: CGPoint(x: 0, y: centreY - 250), endPoint: CGPoint(x: 0, y: centreY - 70))
        for i in -reach...reach {
            let edge = 1 - abs(Double(i)) / Double(reach + 1)
            var layer = context
            layer.opacity = 0.2 + 0.6 * pow(edge, 1.3)
            let r = Double(reach)
            layer.stroke(line(project(Double(i), -r), project(Double(i), r)), with: shading, lineWidth: 0.8)
            layer.stroke(line(project(-r, Double(i)), project(r, Double(i))), with: shading, lineWidth: 0.8)
        }
    }

    /// The flat page on the plane. Its print appears as the line reads it.
    private func drawPage(in context: inout GraphicsContext) {
        let outline = closed([onPlane(0, 0), onPlane(1, 0), onPlane(1, 1), onPlane(0, 1)])
        context.fill(outline, with: .color(LaunchDrawing.ink.opacity(0.07 + 0.05 * settled)))
        context.stroke(outline, with: .color(LaunchDrawing.ink), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        for k in 1...8 {
            let v = 0.1 + Double(k) * 0.09
            guard v <= read else { continue }
            let end = k % 4 == 0 ? 0.55 : 0.88
            context.stroke(line(onPlane(0.12, v), onPlane(end, v)), with: .color(LaunchDrawing.ink.opacity(0.38)), lineWidth: 1)
        }
    }

    /// Flatland's people: figures of more and more sides, a circle, and a line.
    private func drawCitizens(in context: inout GraphicsContext) {
        let people: [(x: Double, y: Double, sides: Int, radius: Double, turn: Double)] = [
            (-5.6, 2.2, 4, 0.62, 0.5), (4.9, -4.6, 3, 0.6, 0.2), (5.4, 3.6, 6, 0.6, 0),
            (-3.0, 6.2, 5, 0.52, 0.3), (-1.5, -6.6, 24, 0.5, 0), (-8.5, 9.5, 3, 0.55, 1.1),
            (9.0, 9.4, 4, 0.6, 0.2), (2.0, 12.5, 6, 0.55, 0.4),
        ]
        for (index, person) in people.enumerated() {
            // Each turns slowly, some one way and some the other.
            let turn = person.turn + time * (index % 2 == 0 ? 0.35 : -0.25)
            let points = (0..<person.sides).map { k -> CGPoint in
                let angle = turn + 2 * Double.pi * Double(k) / Double(person.sides)
                return project(person.x + person.radius * cos(angle), person.y + person.radius * sin(angle))
            }
            let shape = closed(points)
            context.fill(shape, with: .color(LaunchDrawing.background))
            context.stroke(shape, with: .color(LaunchDrawing.dim), style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
        }
        context.stroke(line(project(1.6, 6.6), project(2.9, 6.2)), with: .color(LaunchDrawing.dim),
                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }

    /// The sheet, drawn facet by facet from the back, lit from one side.
    private func drawSheet(in context: inout GraphicsContext) {
        // Dotted lines from its corners down to the page's.
        if settled < 1 {
            for corner in [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)] {
                context.stroke(line(onSheet(corner.0, corner.1), onPlane(corner.0, corner.1)),
                               with: .color(LaunchDrawing.accent.opacity(0.7 * (1 - settled))),
                               style: StrokeStyle(lineWidth: 0.9, dash: [1.5, 4]))
            }
        }
        func node(_ i: Int, _ j: Int) -> (x: Double, y: Double, z: Double) {
            let u = Double(i) / Double(across), v = Double(j) / Double(down)
            let p = flat(u, v)
            return (p.x, p.y, height(u, v))
        }
        // Back to front: the far corner has the smallest i + j.
        for diagonal in 0..<(across + down - 1) {
            for j in 0..<down {
                let i = diagonal - j
                guard i >= 0, i < across else { continue }
                let a = node(i, j), b = node(i + 1, j), c = node(i + 1, j + 1), d = node(i, j + 1)
                let ux = b.x - a.x, uy = b.y - a.y, uz = b.z - a.z
                let vx = d.x - a.x, vy = d.y - a.y, vz = d.z - a.z
                var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx
                let length = max((nx * nx + ny * ny + nz * nz).squareRoot(), 1e-9)
                nx /= length; ny /= length; nz /= length
                let lit = min(max(0.55 + 0.9 * (-0.35 * nx + 0.75 * ny + 0.15 * nz), 0), 1)
                // Folded: grey by its slope. Settled: the white of the page.
                let grey = (70 + 150 * lit) / 255 * (1 - settled) + 0.91 * settled
                let isRead = (Double(j) + 0.5) / Double(down) < read
                let shape = closed([project(a.x, a.y, a.z), project(b.x, b.y, b.z),
                                    project(c.x, c.y, c.z), project(d.x, d.y, d.z)])
                var layer = context
                layer.opacity = (isRead ? 0.97 : 0.55) * (1 - 0.85 * settled)
                layer.fill(shape, with: .color(Color(red: grey, green: grey + 0.024, blue: min(grey + 0.086, 1))))
                layer.stroke(shape, with: .color(LaunchDrawing.background), style: StrokeStyle(lineWidth: 0.6, lineJoin: .round))
            }
        }
        // Depth readings on the part already read.
        if settled < 1 {
            for j in 0...down where Double(j) / Double(down) < read {
                for i in 0...across {
                    let p = onSheet(Double(i) / Double(across), Double(j) / Double(down), lift: 0.03)
                    context.fill(dot(p, 0.9), with: .color(LaunchDrawing.accent.opacity(0.85 * (1 - settled))))
                }
            }
        }
    }

    /// Where the robot's light leaves it.
    private var emitter: CGPoint {
        let middle = onSheet(0.5, read)
        let bob = sin(time * 3) * 1.5
        return CGPoint(x: Double(middle.x) - 6, y: centreY - 170 + bob)
    }

    /// The fan of light and the bright line it draws across the sheet.
    private func drawLaser(in context: inout GraphicsContext) {
        let strength = 1 - settled
        let steps = 40
        let points = (0...steps).map { onSheet(Double($0) / Double(steps), read, lift: 0.03) }
        var fan = Path()
        fan.move(to: emitter)
        fan.addLines(points)
        fan.closeSubpath()
        context.fill(fan, with: .color(LaunchDrawing.accent.opacity(0.13 * strength)))
        for k in [0, 10, 20, 30, 40] {
            let outer = k == 0 || k == 40
            context.stroke(line(emitter, points[k]),
                           with: .color(LaunchDrawing.accent.opacity((outer ? 0.9 : 0.45) * strength)),
                           lineWidth: outer ? 1.3 : 0.7)
        }
        var trace = Path()
        trace.addLines(points)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 2.2))
            layer.stroke(trace, with: .color(LaunchDrawing.accent.opacity(0.9 * strength)), lineWidth: 5)
        }
        context.stroke(trace, with: .color(LaunchDrawing.hot.opacity(strength)),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        // The same line where it lands on the flat page.
        context.stroke(line(onPlane(0, read), onPlane(1, read)),
                       with: .color(LaunchDrawing.accent.opacity(strength)), lineWidth: 1.4)
    }

    /// The book's ladder of dimensions, rising in the sky: a point, a line, a
    /// square, a cube, and the step beyond, a cube within a cube.
    private func drawDimensions(in context: inout GraphicsContext) {
        let dim = LaunchDrawing.dim
        func at(_ dx: Double, _ dy: Double) -> CGPoint { CGPoint(x: centreX + dx, y: centreY + dy) }
        func square(_ centre: CGPoint, _ r: Double) -> [CGPoint] {
            let x = Double(centre.x), y = Double(centre.y)
            return [CGPoint(x: x - r, y: y - r), CGPoint(x: x + r, y: y - r),
                    CGPoint(x: x + r, y: y + r), CGPoint(x: x - r, y: y + r)]
        }
        func pair(_ outer: [CGPoint], _ inner: [CGPoint]) {
            context.stroke(closed(outer), with: .color(dim), lineWidth: 0.9)
            context.stroke(closed(inner), with: .color(dim), lineWidth: 0.9)
            for k in 0..<4 {
                context.stroke(line(outer[k], inner[k]), with: .color(dim), lineWidth: 0.9)
            }
        }
        context.fill(dot(at(48, -144), 1.6), with: .color(dim))
        context.stroke(line(at(63, -150), at(74, -154)), with: .color(dim), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
        context.stroke(closed(square(at(93, -163), 5.5)), with: .color(dim), lineWidth: 0.9)
        pair(square(at(121, -177), 6.5), square(at(125, -181), 6.5))
        // The inner cube drifts, as if the whole were turning.
        pair(square(at(153, -197), 11), square(at(153 + 4 * cos(time * 0.9), -197 - 3 * sin(time * 0.9)), 5.5))
    }

    /// The robot: a small hovering scanner with one lens, looking down.
    private func drawRobot(in context: inout GraphicsContext) {
        let lamp = emitter
        var body = context
        body.translateBy(x: lamp.x, y: lamp.y - 24)
        body.rotate(by: .degrees(-6))
        let ink = LaunchDrawing.ink, background = LaunchDrawing.background, accent = LaunchDrawing.accent
        body.stroke(line(CGPoint(x: 0, y: -13), CGPoint(x: 0, y: -24)), with: .color(ink), lineWidth: 1.4)
        body.fill(dot(CGPoint(x: 0, y: -25.5), 2.2), with: .color(accent))
        let wing = Color(red: 0.53, green: 0.573, blue: 0.678)
        body.fill(closed([CGPoint(x: -27, y: -3), CGPoint(x: -36, y: -8), CGPoint(x: -36, y: 4), CGPoint(x: -27, y: 1)]), with: .color(wing))
        body.fill(closed([CGPoint(x: 27, y: -3), CGPoint(x: 36, y: -8), CGPoint(x: 36, y: 4), CGPoint(x: 27, y: 1)]), with: .color(wing))
        body.fill(Path(roundedRect: CGRect(x: -27, y: -13, width: 54, height: 27), cornerRadius: 11), with: .color(ink))
        body.fill(Path(roundedRect: CGRect(x: -21, y: 8, width: 42, height: 4), cornerRadius: 2),
                  with: .color(Color(red: 0.725, green: 0.761, blue: 0.847)))
        body.fill(Path(roundedRect: CGRect(x: -20, y: -8, width: 40, height: 13), cornerRadius: 6.5), with: .color(background))
        // The lens dims as the light goes out, and blinks once at the end.
        let blink = time > 2.05 && time < 2.2
        let glow = 0.55 + 0.45 * (1 - settled)
        if !blink {
            body.drawLayer { layer in
                layer.addFilter(.blur(radius: 2.2))
                layer.fill(dot(CGPoint(x: 0, y: -1.5), 8), with: .color(accent.opacity(0.25 * glow)))
            }
            body.fill(dot(CGPoint(x: 0, y: -1.5), 4.4), with: .color(accent.opacity(glow)))
            body.fill(dot(CGPoint(x: -1.4, y: -2.9), 1.3), with: .color(LaunchDrawing.hot))
        } else {
            body.stroke(line(CGPoint(x: -4.4, y: -1.5), CGPoint(x: 4.4, y: -1.5)), with: .color(accent),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
        body.fill(dot(CGPoint(x: -13, y: -1.5), 1.1), with: .color(LaunchDrawing.dim))
        body.fill(dot(CGPoint(x: 13, y: -1.5), 1.1), with: .color(LaunchDrawing.dim))
        body.fill(closed([CGPoint(x: -7, y: 14), CGPoint(x: 7, y: 14), CGPoint(x: 4, y: 22), CGPoint(x: -4, y: 22)]),
                  with: .color(Color(red: 0.431, green: 0.478, blue: 0.6)))
        if settled < 1 {
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 2.2))
                layer.fill(dot(lamp, 7), with: .color(accent.opacity(0.7 * (1 - settled))))
            }
            context.fill(dot(lamp, 2), with: .color(LaunchDrawing.hot.opacity(1 - settled)))
        }
    }
}
