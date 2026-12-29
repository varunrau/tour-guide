import SwiftUI

/// The pin dropping onto the map: how high above it, 0 to 1 for showing, and its squash on landing.
struct PinPose {
    var height = 0.0
    var opacity = 0.0
    /// Positive squashes it down and out, negative stretches it up.
    var squash = 0.0
    /// The ring it sends across the paper as it lands, 0 to 1.
    var ripple = 0.0
}

/// The app icon's folded map, as the launch screen shows it, with a pin that drops onto its walk.
/// Measured on the icon's 1024-point square, which the picture reaches beyond to fit the whole shadow.
struct LaunchMap: View {
    var pose = PinPose()

    /// Where the pin lands, and the middle of the dot in its head.
    static let pinBase = CGPoint(x: 464, y: 664)
    static let pinSize = 1.75
    static let pinHead = 64 * pinSize
    static let pinDot = 12 * pinSize

    var body: some View {
        GeometryReader { g in
            Image("LaunchIcon").resizable()
                .frame(width: g.size.width * 1.5, height: g.size.height * 1.5)
                .position(x: g.size.width / 2, y: g.size.height / 2)
            if pose.opacity > 0 {
                Canvas { context, size in
                    context.scaleBy(x: size.width / 1024, y: size.height / 1024)
                    pin(in: &context)
                }
            }
        }
    }

    private func pin(in context: inout GraphicsContext) {
        let base = LaunchMap.pinBase, red = hex(0xFF4F2E), navy = hex(0x0E2766)
        if pose.ripple > 0, pose.ripple < 1 {
            let w = 40 + 260 * pose.ripple, h = w * 0.45
            context.stroke(Path(ellipseIn: CGRect(x: base.x - w / 2, y: base.y - h / 2, width: w, height: h)), with: .color(red.opacity(1 - pose.ripple)), lineWidth: 9 * (1 - pose.ripple) + 2)
        }
        let near = max(0.35, 1 - pose.height / 140)
        context.fill(Path(ellipseIn: CGRect(x: base.x - 40 * near, y: base.y - 14 * near, width: 80 * near, height: 28 * near)), with: .color(navy.opacity(0.4 * near * pose.opacity)))

        var pin = context
        pin.translateBy(x: base.x, y: base.y - pose.height)
        pin.scaleBy(x: (1 + pose.squash * 0.6) * LaunchMap.pinSize, y: (1 - pose.squash) * LaunchMap.pinSize)
        pin.opacity = pose.opacity
        let r = 31.0, c = CGPoint(x: 0, y: -64)
        var drop = Path()
        drop.move(to: .zero)
        drop.addCurve(to: CGPoint(x: -r, y: c.y), control1: CGPoint(x: -7, y: -22), control2: CGPoint(x: -r, y: c.y + 24))
        drop.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        drop.addCurve(to: .zero, control1: CGPoint(x: r, y: c.y + 24), control2: CGPoint(x: 7, y: -22))
        drop.closeSubpath()
        pin.fill(drop, with: .color(red))
        // The side away from the light.
        var shade = pin
        shade.clip(to: Path(CGRect(x: 9, y: -100, width: 40, height: 100)))
        shade.fill(drop, with: .color(hex(0xC22C10)))
        pin.fill(Path(ellipseIn: CGRect(x: c.x - 12, y: c.y - 12, width: 24, height: 24)), with: .color(.white))
    }
}

private func hex(_ value: UInt32, _ opacity: Double = 1) -> Color {
    Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255).opacity(opacity)
}

/// The launch animation's timing: seconds from when the library is ready to the pin's pose.
enum LaunchMotion {
    /// When the pin's dot starts to open onto the library, and when the opening fills the screen.
    static let opens = 0.6
    static let opened = 1.2

    static func pose(_ t: Double) -> PinPose {
        var pose = PinPose()
        // The pin falls from above the map, lands with a squash and settles.
        let fall = progress(t, from: 0, to: 0.28)
        pose.opacity = smooth(progress(t, from: 0, to: 0.08))
        pose.height = t < 0.28 ? 340 * (1 - fall * fall) : 0
        if t >= 0.28 { pose.squash = 0.2 * exp(-10 * (t - 0.28)) * cos(26 * (t - 0.28)) }
        pose.ripple = progress(t, from: 0.28, to: 0.83)
        return pose
    }

    /// How far open the pin's dot is, 0 to 1.
    static func opening(_ t: Double) -> Double {
        let p = progress(t, from: opens, to: opened)
        return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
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

/// The icon's map with a pin dropping onto it, and the library opening out of the pin's dot.
struct LaunchFrame: View {
    var pose: PinPose
    var opening: Double
    var size: CGSize

    /// The icon's square, on which the launch screen's image is drawn half as large again.
    static let side = 1024.0 / 3

    var body: some View {
        let push = 1 + 1.6 * pow(opening, 1.3)
        // The camera moves in on the dot, so the dot stays put while everything round it grows.
        let still = Self.side / 1024, scale = still * push
        let dot = CGPoint(x: size.width / 2 + (LaunchMap.pinBase.x - 512) * still, y: size.height / 2 + (LaunchMap.pinBase.y - LaunchMap.pinHead - 512) * still)
        let far = hypot(max(dot.x, size.width - dot.x), max(dot.y, size.height - dot.y))
        let radius = opening > 0 ? LaunchMap.pinDot * scale + (far - LaunchMap.pinDot * scale) * opening : 0
        ZStack {
            Color("LaunchBackground")
            LaunchMap(pose: pose)
                .frame(width: Self.side, height: Self.side)
                .scaleEffect(push, anchor: UnitPoint(x: (LaunchMap.pinBase.x) / 1024, y: (LaunchMap.pinBase.y - LaunchMap.pinHead) / 1024))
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
/// Then a pin drops onto the map, and its dot opens onto the library.
struct LaunchSplash: View {
    /// The library has had its first refresh.
    var loaded: Bool
    /// Called as the pin starts to open, and when the library is fully showing.
    var reveal: () -> Void
    var done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shownLongEnough = false
    @State private var began: Date?

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation) { timeline in
                let t = began.map { timeline.date.timeIntervalSince($0) }
                if still {
                    LaunchFrame(pose: PinPose(), opening: 0, size: geometry.size)
                        .opacity(1 - LaunchMotion.progress(t ?? -1, from: 0, to: 0.35))
                } else if let t {
                    LaunchFrame(pose: LaunchMotion.pose(t), opening: LaunchMotion.opening(t), size: geometry.size)
                } else {
                    LaunchFrame(pose: PinPose(), opening: 0, size: geometry.size)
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
