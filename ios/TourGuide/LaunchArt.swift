import SwiftUI

/// Where each moving part of the app icon is: how far the map is folded, how high each landmark has jumped,
/// the clock's hands, and a glint running down the river.
struct IconPose {
    /// 1 for the folded map in the icon, 0 for laid flat.
    var fold = 1.0
    var domeLift = 0.0
    /// Positive squashes a landmark down and out, negative stretches it up.
    var domeSquash = 0.0
    var towerLift = 0.0
    var towerSquash = 0.0
    /// Clockwise from twelve, in radians.
    var minuteHand = Double.pi / 3
    var hourHand = -Double.pi / 3
    /// How far down the river the glint has run, 0 to 1, and how bright it is.
    var glint = 0.0
    var glintOpacity = 0.0
    /// A pin dropping onto the map: how high above it, 0 to 1 for showing, and its squash on landing.
    var pinHeight = 0.0
    var pinOpacity = 0.0
    var pinSquash = 0.0
    /// The ring the pin sends across the paper as it lands, 0 to 1.
    var ripple = 0.0
}

/// The app icon's folded city map with its two pop-up landmarks, drawn in parts so each can move.
/// Drawn on a 1024-point square, the icon's own size, and scaled to fit.
struct IconArt: View {
    var pose = IconPose()

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 1024, y: size.height / 1024)
            draw(in: &context)
        }
    }

    // MARK: The map

    /// The map's top and bottom edges at each fold, from the icon.
    private static let top: [CGPoint] = [.init(x: 228, y: 352), .init(x: 370, y: 318), .init(x: 515, y: 372), .init(x: 637, y: 320), .init(x: 800, y: 362)]
    private static let bottom: [CGPoint] = [.init(x: 105, y: 776), .init(x: 330, y: 738), .init(x: 515, y: 792), .init(x: 690, y: 746), .init(x: 918, y: 772)]
    private static let folds = [0, 0.26, 0.5, 0.715, 1]

    private func edge(_ points: [CGPoint], _ i: Int) -> CGPoint {
        let flat = mix(points[0], points[4], IconArt.folds[i])
        return mix(flat, points[i], pose.fold)
    }

    /// A point on the map's face: u runs left to right, v top to bottom, and both bend over the folds.
    private func point(_ u: Double, _ v: Double) -> CGPoint {
        let folds = IconArt.folds
        let i = max(0, min(3, (folds.lastIndex { $0 <= u } ?? 0)))
        let s = (u - folds[i]) / (folds[i + 1] - folds[i])
        let top = mix(edge(IconArt.top, i), edge(IconArt.top, i + 1), s)
        let bottom = mix(edge(IconArt.bottom, i), edge(IconArt.bottom, i + 1), s)
        return mix(top, bottom, v)
    }

    /// A line across the map through the given points, finely divided so it bends with the paper.
    private func line(_ points: [(Double, Double)], closed: Bool = false) -> Path {
        var path = Path()
        let points = closed ? points + [points[0]] : points
        for (n, (a, b)) in zip(points, points.dropFirst()).enumerated() {
            for k in 0...24 where n == 0 || k > 0 {
                let s = Double(k) / 24
                let p = point(a.0 + (b.0 - a.0) * s, a.1 + (b.1 - a.1) * s)
                if n == 0 && k == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        }
        if closed { path.closeSubpath() }
        return path
    }

    private func panel(_ i: Int, inset: Double = 0) -> [(Double, Double)] {
        let f = IconArt.folds
        return [(f[i], inset), (f[i + 1], inset), (f[i + 1], 1 - inset), (f[i], 1 - inset)]
    }

    /// The river's middle, v for a given u.
    private func river(_ u: Double) -> Double { 0.3 + 0.27 * u + 0.035 * sin(u * 2 * .pi * 1.1 + 0.4) }

    private func riverPath(from a: Double, to b: Double) -> Path {
        var path = Path()
        let steps = max(2, Int((b - a) * 120))
        for k in 0...steps {
            let u = a + (b - a) * Double(k) / Double(steps)
            let p = point(u, river(u))
            if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }

    private func draw(in context: inout GraphicsContext) {
        let outline = line([(0, 0), (1, 0), (1, 1), (0, 1)], closed: true)
        let rounded = StrokeStyle(lineWidth: 18, lineJoin: .round)

        // Shadow, then the paper's thickness, then its face.
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 26))
            let shadow = outline.offsetBy(dx: 6, dy: 46)
            layer.fill(shadow, with: .color(hex(0x0B4F9C, 0.32)))
        }
        let rim = outline.offsetBy(dx: 0, dy: 20)
        context.fill(rim, with: .color(hex(0xE9CDA3)))
        context.stroke(rim, with: .color(hex(0xE9CDA3)), style: rounded)
        context.fill(outline, with: .color(hex(0xFDF0DC)))
        context.stroke(outline, with: .color(hex(0xFDF0DC)), style: rounded)

        // Blocks, with the park and the streets drawn over them, all kept on the paper.
        var face = context
        face.clip(to: outline)
        drawFace(in: &face)

        landmark(in: &context, at: point(0.25, 0.87), lift: pose.domeLift, squash: pose.domeSquash, shadow: CGSize(width: 125, height: 26)) { domeHall(in: &$0) }
        landmark(in: &context, at: point(0.77, 0.32), lift: pose.towerLift, squash: pose.towerSquash, shadow: CGSize(width: 70, height: 16)) { clockTower(in: &$0) }
        if pose.pinOpacity > 0 { pin(in: &context) }
    }

    // MARK: The pin

    /// Where the pin lands, and the middle of the dot in its head, on the 1024-point square.
    static var pinBase: CGPoint { IconArt().point(0.52, 0.68) }
    static let pinSize = 1.75
    static let pinHead = 64 * pinSize
    static let pinDot = 12 * pinSize

    private func pin(in context: inout GraphicsContext) {
        let base = IconArt.pinBase
        if pose.ripple > 0, pose.ripple < 1 {
            let w = 40 + 260 * pose.ripple, h = w * 0.32
            context.stroke(Path(ellipseIn: CGRect(x: base.x - w / 2, y: base.y - h / 2, width: w, height: h)), with: .color(hex(0xE23B2E, 0.8 * (1 - pose.ripple))), lineWidth: 9 * (1 - pose.ripple) + 2)
        }
        landmark(in: &context, at: base, lift: pose.pinHeight, squash: pose.pinSquash, shadow: CGSize(width: 80, height: 20)) { pin in
            pin.opacity = pose.pinOpacity
            pin.scaleBy(x: IconArt.pinSize, y: IconArt.pinSize)
            let r = 31.0, c = CGPoint(x: 0, y: -64.0)
            var drop = Path()
            drop.move(to: .zero)
            drop.addCurve(to: CGPoint(x: -r, y: c.y), control1: CGPoint(x: -7, y: -22), control2: CGPoint(x: -r, y: c.y + 24))
            drop.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            drop.addCurve(to: .zero, control1: CGPoint(x: r, y: c.y + 24), control2: CGPoint(x: 7, y: -22))
            drop.closeSubpath()
            pin.fill(drop, with: .linearGradient(Gradient(colors: [hex(0xFF6B57), hex(0xE23B2E)]), startPoint: CGPoint(x: -r, y: c.y - r), endPoint: CGPoint(x: r, y: 0)))
            pin.fill(Path(ellipseIn: CGRect(x: c.x - 12, y: c.y - 12, width: 24, height: 24)), with: .color(.white))
        }
    }

    private func drawFace(in context: inout GraphicsContext) {
        var blocks = Path()
        for i in 0..<4 { blocks.addPath(line(panel(i, inset: 0.05).map { ($0.0 == 0 ? 0.035 : $0.0 == 1 ? 0.965 : $0.0, $0.1) }, closed: true)) }
        context.fill(blocks, with: .color(hex(0xF8CF9E)))
        context.fill(line([(0.06, 0.06), (0.33, 0.06), (0.35, 0.21), (0.17, 0.25), (0.07, 0.24)], closed: true), with: .color(hex(0x7DCB3B)))
        context.fill(line([(0.06, 0.06), (0.33, 0.06), (0.335, 0.1), (0.07, 0.11)], closed: true), with: .color(hex(0x93D84F)))

        let street = StrokeStyle(lineWidth: 13, lineCap: .round, lineJoin: .round)
        let streets: [[(Double, Double)]] = [
            [(0.03, 0.27), (0.4, 0.25), (0.97, 0.2)],
            [(0.03, 0.66), (0.5, 0.71), (0.97, 0.76)],
            [(0.03, 0.86), (0.6, 0.88), (0.97, 0.9)],
            [(0.21, 0.27), (0.19, 0.97)],
            [(0.4, 0.04), (0.42, 0.97)],
            [(0.61, 0.04), (0.6, 0.97)],
            [(0.84, 0.04), (0.83, 0.97)],
            [(0.4, 0.42), (0.61, 0.38)],
            [(0.61, 0.15), (0.97, 0.1)],
        ]
        for s in streets { context.stroke(line(s), with: .color(hex(0xFDF0DC)), style: street) }

        // The river, with a bank of street on each side.
        let water = riverPath(from: 0, to: 1)
        context.stroke(water, with: .color(hex(0xFDF0DC)), style: StrokeStyle(lineWidth: 58, lineJoin: .round))
        context.stroke(water, with: .color(hex(0x3FD7D1)), style: StrokeStyle(lineWidth: 34, lineJoin: .round))
        context.stroke(riverPath(from: 0, to: 1).offsetBy(dx: 0, dy: -7), with: .color(hex(0x7BE6E0, 0.55)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
        if pose.glintOpacity > 0 {
            let head = pose.glint * 1.2
            let glint = riverPath(from: max(0, head - 0.2), to: min(1, head))
            context.stroke(glint, with: .color(.white.opacity(0.85 * pose.glintOpacity)), style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
        }

        // Light on the panels that face up, shade on the ones that face away, so the folds read.
        for i in 0..<4 {
            let face = line(panel(i), closed: true)
            context.fill(face, with: .color(i.isMultiple(of: 2) ? .white.opacity(0.07 * pose.fold) : hex(0x8A5A1E, 0.07 * pose.fold)))
        }
    }

    // MARK: The landmarks

    /// Draws a landmark standing at a point on the map, lifted and squashed about its base, over its shadow.
    private func landmark(in context: inout GraphicsContext, at base: CGPoint, lift: Double, squash: Double, shadow: CGSize, draw: (inout GraphicsContext) -> Void) {
        let near = max(0.35, 1 - lift / 140)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 8))
            let w = shadow.width * near, h = shadow.height * near
            layer.fill(Path(ellipseIn: CGRect(x: base.x + 30 - w / 2, y: base.y - h / 2 + 4, width: w, height: h)), with: .color(hex(0x7A4A12, 0.22 * near)))
        }
        var local = context
        local.translateBy(x: base.x, y: base.y - lift)
        local.scaleBy(x: 1 + squash * 0.6, y: 1 - squash)
        draw(&local)
    }

    private func domeHall(in context: inout GraphicsContext) {
        // Side, front, roof slab, dome.
        context.fill(poly([(82, 0), (106, -12), (106, -128), (82, -118)]), with: .color(hex(0xE29A1E)))
        context.fill(Path(CGRect(x: -104, y: -118, width: 186, height: 118)), with: .linearGradient(Gradient(colors: [hex(0xFBC43C), hex(0xF3AE26)]), startPoint: CGPoint(x: 0, y: -118), endPoint: .zero))
        context.fill(poly([(-112, -122), (-90, -136), (118, -136), (96, -122)]), with: .color(hex(0xF7974A)))
        context.fill(Path(CGRect(x: -112, y: -122, width: 208, height: 22)), with: .color(hex(0xEE7522)))
        context.fill(poly([(96, -100), (118, -114), (118, -136), (96, -122)]), with: .color(hex(0xD65F19)))
        var dome = Path()
        dome.addArc(center: CGPoint(x: 3, y: -136), radius: 80, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        dome.closeSubpath()
        context.fill(dome.applying(CGAffineTransform(a: 1, b: 0, c: 0, d: 0.95, tx: 0, ty: -6.8)), with: .linearGradient(Gradient(colors: [hex(0x3CC4B1), hex(0x169A8D)]), startPoint: CGPoint(x: -70, y: -200), endPoint: CGPoint(x: 80, y: -140)))
        context.fill(Path(ellipseIn: CGRect(x: -10, y: -232, width: 26, height: 26)), with: .color(hex(0x1FA597)))
        context.fill(Path(ellipseIn: CGRect(x: -5, y: -228, width: 9, height: 9)), with: .color(.white.opacity(0.35)))
        // Door and windows.
        context.fill(arch(x: -22, width: 44, top: -84, bottom: 0), with: .color(hex(0x1D3A5C)))
        context.fill(arch(x: -82, width: 22, top: -76, bottom: -36), with: .color(hex(0x1D3A5C)))
        context.fill(arch(x: 38, width: 22, top: -76, bottom: -36), with: .color(hex(0x1D3A5C)))
    }

    private func clockTower(in context: inout GraphicsContext) {
        context.fill(poly([(45, 0), (72, -12), (72, -200), (45, -190)]), with: .color(hex(0xE29A1E)))
        context.fill(Path(CGRect(x: -45, y: -190, width: 90, height: 190)), with: .linearGradient(Gradient(colors: [hex(0xFBC43C), hex(0xF3AE26)]), startPoint: CGPoint(x: 0, y: -190), endPoint: .zero))
        // Cornice, then the pyramid roof and its finial.
        context.fill(poly([(-56, -212), (-34, -224), (86, -224), (64, -212)]), with: .color(hex(0xF7974A)))
        context.fill(Path(CGRect(x: -56, y: -212, width: 120, height: 22)), with: .color(hex(0xEE7522)))
        context.fill(poly([(64, -190), (86, -202), (86, -224), (64, -212)]), with: .color(hex(0xD65F19)))
        context.fill(poly([(-50, -216), (14, -306), (64, -216)]), with: .color(hex(0xF07B24)))
        context.fill(poly([(64, -216), (14, -306), (84, -224)]), with: .color(hex(0xCF5B18)))
        context.fill(Path(ellipseIn: CGRect(x: 3, y: -324, width: 22, height: 22)), with: .color(hex(0xF07B24)))
        // Clock face and hands.
        let center = CGPoint(x: 0, y: -140)
        context.fill(Path(ellipseIn: CGRect(x: -31, y: -171, width: 62, height: 62)), with: .color(hex(0xFFF5E3)))
        context.stroke(Path(ellipseIn: CGRect(x: -31, y: -171, width: 62, height: 62)), with: .color(hex(0xE9B85A)), lineWidth: 3)
        for (angle, length) in [(pose.hourHand, 15.0), (pose.minuteHand, 22.0)] {
            var hand = Path()
            hand.move(to: center)
            hand.addLine(to: CGPoint(x: center.x + sin(angle) * length, y: center.y - cos(angle) * length))
            context.stroke(hand, with: .color(hex(0x1D3A5C)), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
        }
        context.fill(Path(ellipseIn: CGRect(x: -4, y: -144, width: 8, height: 8)), with: .color(hex(0x1D3A5C)))
        context.fill(arch(x: -18, width: 36, top: -72, bottom: 0), with: .color(hex(0x1D3A5C)))
    }

    private func poly(_ points: [(Double, Double)]) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return path
    }

    /// A doorway or window with a round top.
    private func arch(x: Double, width: Double, top: Double, bottom: Double) -> Path {
        var path = Path()
        let r = width / 2
        path.move(to: CGPoint(x: x, y: bottom))
        path.addLine(to: CGPoint(x: x, y: top + r))
        path.addArc(center: CGPoint(x: x + r, y: top + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: x + width, y: bottom))
        path.closeSubpath()
        return path
    }
}

private func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
    CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
}

private func hex(_ value: UInt32, _ opacity: Double = 1) -> Color {
    Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255).opacity(opacity)
}

/// The launch animation's timing: seconds from when the library is ready to the pose of every part.
enum LaunchMotion {
    /// When the pin's dot starts to open onto the library, and when the opening fills the screen.
    static let opens = 1.02
    static let opened = 1.62

    static func pose(_ t: Double) -> IconPose {
        var pose = IconPose()
        (pose.domeLift, pose.domeSquash) = hop(t)
        (pose.towerLift, pose.towerSquash) = hop(t - 0.11)
        let turn = smooth(progress(t, from: 0.08, to: 0.72))
        pose.minuteHand += 2 * .pi * turn
        pose.hourHand += .pi / 6 * turn
        glint(&pose, progress(t, from: 0.05, to: 0.8))
        // The pin falls from above the map, lands with a squash and settles.
        let fall = progress(t, from: 0.42, to: 0.7)
        pose.pinOpacity = smooth(progress(t, from: 0.42, to: 0.5))
        pose.pinHeight = t < 0.7 ? 340 * (1 - fall * fall) : 0
        if t >= 0.7 { pose.pinSquash = 0.2 * exp(-10 * (t - 0.7)) * cos(26 * (t - 0.7)) }
        pose.ripple = progress(t, from: 0.7, to: 1.25)
        return pose
    }

    /// While waiting, a glint runs down the river every so often.
    static func waiting(_ waited: Double) -> IconPose {
        var pose = IconPose()
        let cycle = (waited - 0.9).truncatingRemainder(dividingBy: 1.8)
        if waited > 0.9, cycle < 1.1 { glint(&pose, progress(cycle, from: 0, to: 1.1)) }
        return pose
    }

    /// How far open the pin's dot is, 0 to 1.
    static func opening(_ t: Double) -> Double {
        let p = progress(t, from: opens, to: opened)
        return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
    }

    private static func glint(_ pose: inout IconPose, _ p: Double) {
        pose.glint = p
        pose.glintOpacity = p > 0 && p < 1 ? sin(.pi * p) : 0
    }

    /// A little jump: crouch, leap, and land with a wobble. Lift in points, squash as a fraction.
    private static func hop(_ t: Double) -> (Double, Double) {
        switch t {
        case ..<0: return (0, 0)
        case ..<0.09: return (0, 0.1 * sin(t / 0.09 * .pi / 2))
        case ..<0.4:
            let p = (t - 0.09) / 0.31
            return (52 * sin(.pi * p), 0.1 * pow(1 - p, 4) - 0.07 * sin(.pi * p))
        default:
            let p = t - 0.4
            return (0, 0.13 * exp(-9 * p) * cos(30 * p))
        }
    }

    static func progress(_ t: Double, from a: Double, to b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
    static func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}

/// The screen over the library while it opens, with a hole the size of the pin's dot that grows to fill it.
nonisolated struct LaunchCover: Shape {
    var center: CGPoint
    var radius: Double

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -10, dy: -10))
        if radius > 0 { path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)) }
        return path
    }
}

/// The icon's map, its landmarks playing and a pin dropping, with the library opening out of the pin's dot.
struct LaunchFrame: View {
    var pose: IconPose
    var opening: Double
    var size: CGSize

    /// The launch screen's image is the same art, 1024 pixels at 3x.
    static let side = 1024.0 / 3

    var body: some View {
        let push = 1 + 1.6 * pow(opening, 1.3)
        // The camera moves in on the dot, so the dot stays put while everything round it grows.
        let still = Self.side / 1024, scale = still * push
        let dot = CGPoint(x: size.width / 2 + (IconArt.pinBase.x - 512) * still, y: size.height / 2 + (IconArt.pinBase.y - IconArt.pinHead - 512) * still)
        let far = hypot(max(dot.x, size.width - dot.x), max(dot.y, size.height - dot.y))
        let radius = opening > 0 ? IconArt.pinDot * scale + (far - IconArt.pinDot * scale) * opening : 0
        ZStack {
            Color("LaunchBackground")
            IconArt(pose: pose)
                .frame(width: Self.side, height: Self.side)
                .scaleEffect(push, anchor: UnitPoint(x: (IconArt.pinBase.x) / 1024, y: (IconArt.pinBase.y - IconArt.pinHead) / 1024))
                .position(x: size.width / 2, y: size.height / 2)
        }
        .frame(width: size.width, height: size.height)
        .mask { LaunchCover(center: dot, radius: radius).fill(style: FillStyle(eoFill: true)) }
        .overlay {
            // A soft rim of light round the opening.
            if opening > 0, opening < 1 {
                Circle().stroke(.white.opacity(0.7 * (1 - opening)), lineWidth: 3 + 8 * opening)
                    .frame(width: 2 * radius, height: 2 * radius)
                    .position(dot)
                    .blur(radius: 2 + 6 * opening)
            }
        }
    }
}

/// What opens the app: the icon's map as the launch screen left it, until the library is ready.
/// Then the landmarks hop, the clock goes round, a pin drops onto the map, and its dot opens onto the library.
struct LaunchSplash: View {
    /// The library has had its first refresh.
    var loaded: Bool
    /// Called as the pin starts to open, and when the library is fully showing.
    var reveal: () -> Void
    var done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown = Date.now
    @State private var shownLongEnough = false
    @State private var began: Date?

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation) { timeline in
                let t = began.map { timeline.date.timeIntervalSince($0) }
                if still {
                    LaunchFrame(pose: IconPose(), opening: 0, size: geometry.size)
                        .opacity(1 - LaunchMotion.progress(t ?? -1, from: 0, to: 0.35))
                } else if let t {
                    LaunchFrame(pose: LaunchMotion.pose(t), opening: LaunchMotion.opening(t), size: geometry.size)
                } else {
                    LaunchFrame(pose: LaunchMotion.waiting(timeline.date.timeIntervalSince(shown)), opening: 0, size: geometry.size)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(began == nil)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .seconds(0.5))
            shownLongEnough = true
            if loaded { begin() }
            // A slow network doesn't hold the library back for long.
            try? await Task.sleep(for: .seconds(2))
            begin()
        }
        .onChange(of: loaded) { if loaded, shownLongEnough { begin() } }
    }

    private func begin() {
        guard began == nil else { return }
        began = .now
        Task {
            try? await Task.sleep(for: .seconds(still ? 0 : LaunchMotion.opens))
            reveal()
            try? await Task.sleep(for: .seconds(still ? 0.4 : LaunchMotion.opened - LaunchMotion.opens + 0.05))
            done()
        }
    }
}
