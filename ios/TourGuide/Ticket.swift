import SwiftUI

/// A tour's colours, which its ticket is printed in and its pages are tinted with.
nonisolated struct TicketColor: Equatable, Sendable {
    let paper: RGB
    /// The walk's line on a pale ticket, and links on the tour's pages.
    let line: RGB
    let ink: RGB
    /// A second shade of the paper, for parks.
    let shade: RGB

    /// The colours for tours that don't bring their own.
    static let all: [TicketColor] = [
        .init("#ff4f2e", "#ffd3c7", "#3a0a00", "#c22c10"), .init("#1c3f94", "#8fd0ff", "#ffffff", "#3b66c9"),
        .init("#ffd23d", "#0f6b4f", "#2d2100", "#f0a800"), .init("#ffc2d9", "#d3134f", "#4a0320", "#f58bb2"),
        .init("#0f5e55", "#ffcf4a", "#ffffff", "#2f8a7d"), .init("#f08a24", "#5a1408", "#3a1100", "#ffb765"),
        .init("#8fdcf0", "#0a4fa0", "#04263f", "#4bb4d8"), .init("#5b2fb8", "#ffb3e0", "#ffffff", "#8558e0"),
        .init("#efe3cf", "#c2410c", "#33241a", "#d3bd99"), .init("#e6331f", "#26090a", "#ffffff", "#ff8066"),
        .init("#cfe0a5", "#2c5e2e", "#1d3010", "#9dbb63"), .init("#f6b9a3", "#c42a14", "#48120a", "#e98a6d"),
    ]
    /// For the ticket that isn't a tour yet, and anywhere no tour is meant.
    static let plain = TicketColor("#1d1a18", "#f4f1ec", "#f4f1ec", "#4a443e")

    private init(_ paper: String, _ line: String, _ ink: String, _ shade: String) {
        (self.paper, self.line, self.ink, self.shade) = (RGB(hex: paper)!, RGB(hex: line)!, RGB(hex: ink)!, RGB(hex: shade)!)
    }

    /// Everything else worked out from the colour whoever made the tour chose.
    init(_ paper: RGB) {
        let black = RGB(hex: "#120806")!
        self.paper = paper
        ink = paper.luminance > 0.2 ? paper.mixed(with: black, 0.84) : .white
        line = paper.mixed(with: black, 0.6)
        shade = paper.luminance > 0.2 ? paper.mixed(with: line, 0.3) : paper.mixed(with: .white, 0.25)
    }

    /// Pale enough that the walk is drawn dark on it, rather than white.
    var isPale: Bool { paper.luminance > 0.45 }
    var inkIsLight: Bool { ink.luminance > 0.5 }

    // The art's own shades.
    var street: RGB { paper.mixed(with: .white, isPale ? 0.72 : 0.3) }
    var park: RGB { paper.mixed(with: shade, isPale ? 0.55 : 0.42) }
    var water: RGB { isPale ? paper.mixed(with: line, 0.34) : paper.mixed(with: .black, 0.3) }
    var building: RGB { paper.mixed(with: isPale ? shade : .black, isPale ? 0.3 : 0.1) }
    var walk: RGB { isPale ? line : .white }
    var ahead: RGB { inkIsLight ? paper.mixed(with: .black, 0.62) : ink }

    /// For links and numbers on a page. The app makes it stand out in light and dark.
    var accent: RGB { isPale ? line : paper }

    // MARK: Which tour gets which

    /// Tours without a colour of their own each take the one used least so far, and keep it.
    @MainActor private static var given = UserDefaults.standard.dictionary(forKey: "ticketColors") as? [String: Int] ?? [:]

    @MainActor static func give(to ids: [String]) {
        let new = ids.filter { given[$0] == nil }
        guard !new.isEmpty else { return }
        for id in new {
            let uses = Dictionary(grouping: given.values, by: \.self).mapValues(\.count)
            given[id] = all.indices.min { (uses[$0] ?? 0, $0) < (uses[$1] ?? 0, $1) }
        }
        UserDefaults.standard.set(given, forKey: "ticketColors")
    }

    @MainActor static func of(_ id: String, accent: String?) -> TicketColor {
        if let rgb = accent.flatMap(RGB.init(hex:)) { return TicketColor(rgb) }
        if let i = given[id], all.indices.contains(i) { return all[i] }
        return all[id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF } % all.count]
    }
}

nonisolated extension RGB {
    static let white = RGB(hex: "#ffffff")!
    static let black = RGB(hex: "#000000")!

    func mixed(with other: RGB, _ amount: Double) -> RGB {
        var result = self
        result.parts = zip(parts, other.parts).map { $0 + ($1 - $0) * amount }
        return result
    }

    var color: Color { Color(red: parts[0], green: parts[1], blue: parts[2]) }
}

extension Tour {
    var ticket: TicketColor { .of(id, accent: accentColor) }
}

extension TicketColor {
    /// The page behind a ticket: a breath of its colour.
    var page: Color { Color(light: paper.mixed(with: .white, 0.8), dark: paper.mixed(with: RGB(hex: "#0f0d0c")!, 0.84)) }
    /// A panel on that page.
    var panel: Color { Color(light: paper.mixed(with: .white, 0.93), dark: paper.mixed(with: RGB(hex: "#1b1816")!, 0.82)) }
    /// Words and buttons on that page.
    var pageInk: Color { Color(light: paper.mixed(with: RGB(hex: "#120806")!, 0.84), dark: paper.mixed(with: .white, 0.86)) }
}

extension Color {
    init(light: RGB, dark: RGB) {
        let light = UIColor(light), dark = UIColor(dark)
        self.init(uiColor: UIColor { @Sendable in $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// The page wherever no one tour sets the colour.
    static let paper = Color(light: RGB(hex: "#f4f1ec")!, dark: RGB(hex: "#141210")!)
    static let panel = Color(light: RGB(hex: "#fffdfa")!, dark: RGB(hex: "#231f1c")!)
    static let ink = Color(light: RGB(hex: "#1d1a18")!, dark: RGB(hex: "#f4f1ec")!)
}

extension Font {
    /// The heavy, tight lettering on tickets and page titles, growing with the text size.
    static func ticket(_ size: CGFloat, _ weight: UIFont.Weight = .heavy, like style: UIFont.TextStyle = .title1) -> Font {
        Font(UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight)))
    }
}

/// A ticket: rounded corners, and a half circle bitten out of two sides where it tears.
nonisolated struct TicketShape: InsettableShape {
    var corner = 24.0
    var notch = 12.0
    /// How far the tear is from the end: the bottom, or the trailing side of a ticket lying down.
    var stub: Double
    /// Torn across rather than down.
    var lying = false
    var inset = 0.0

    var animatableData: Double { get { stub } set { stub = newValue } }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset), c = min(max(0, corner - inset), r.width / 2, r.height / 2), n = notch + inset
        // The outline in one go, clockwise from the top left. A bite curves inwards, against the way round.
        func bite(_ path: inout Path, at center: CGPoint, from start: Double) {
            path.addArc(center: center, radius: n, startAngle: .degrees(start), endAngle: .degrees(start - 180), clockwise: true)
        }
        return Path { path in
            let tear = lying ? rect.maxX - stub : rect.maxY - stub, torn = stub > 0
            path.move(to: CGPoint(x: r.minX + c, y: r.minY))
            if torn, lying { bite(&path, at: CGPoint(x: tear, y: rect.minY), from: 180) }
            path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: c)
            if torn, !lying { bite(&path, at: CGPoint(x: rect.maxX, y: tear), from: 270) }
            path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: c)
            if torn, lying { bite(&path, at: CGPoint(x: tear, y: rect.maxY), from: 0) }
            path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: c)
            if torn, !lying { bite(&path, at: CGPoint(x: rect.minX, y: tear), from: 90) }
            path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: c)
            path.closeSubpath()
        }
    }

    func inset(by amount: CGFloat) -> TicketShape { var s = self; s.inset += amount; return s }
}

/// The row of dots a ticket tears along.
struct Perforation: View {
    var down = false
    var dot = 2.0
    var body: some View {
        Dots(down: down)
            .frame(width: down ? dot : nil, height: down ? nil : dot)
            .accessibilityHidden(true)
    }

    private struct Dots: Shape {
        let down: Bool
        nonisolated func path(in rect: CGRect) -> Path {
            let dot = down ? rect.width : rect.height, length = down ? rect.height : rect.width
            guard dot > 0 else { return Path() }
            // Spread so the last one lands at the end.
            let gaps = max(1, ((length - dot) / (dot * 3)).rounded()), step = (length - dot) / gaps
            return Path { path in
                for i in 0...Int(gaps) {
                    let at = Double(i) * step
                    path.addEllipse(in: CGRect(x: rect.minX + (down ? 0 : at), y: rect.minY + (down ? at : 0), width: dot, height: dot))
                }
            }
        }
    }
}

/// The one thing to do on a page, printed in the ticket's colours.
struct TicketButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var fill: Color = .ink
    var label: Color = .paper
    var wide = true

    init(fill: Color = .ink, label: Color = .paper, wide: Bool = true) { (self.fill, self.label, self.wide) = (fill, label, wide) }
    init(_ ticket: TicketColor) { self.init(fill: ticket.paper.color, label: ticket.ink.color) }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ticket(18, .bold, like: .headline))
            .foregroundStyle(label)
            .padding(.horizontal, 22).padding(.vertical, 12)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 56 : 48)
            .background(fill, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

extension View {
    /// A form or list on the app's own paper.
    func onPaper() -> some View { scrollContentBackground(.hidden).background(Color.paper) }
}

/// How far someone has got with a tour.
nonisolated enum TourProgress: Equatable, Sendable {
    case fresh, at(Int), finished

    init(stop: String?, of tour: Tour?) {
        guard let stop, let tour, let i = tour.stops.firstIndex(where: { $0.id == stop }) else { self = .fresh; return }
        // Opening the only stop, or the last, finishes a tour, as when picking up where you left off.
        self = i == tour.stops.count - 1 ? .finished : .at(i)
    }

    /// The stop to begin at.
    var stop: Int { if case .at(let i) = self { i } else { 0 } }
}

extension Store {
    func progress(in id: String) -> TourProgress { TourProgress(stop: leftOff[id]?.stop, of: tours[id]) }

    /// A tour as it's shown: in the language chosen for it.
    func shown(_ id: String) -> Tour? { tours[id].map { $0.translated(to: language(for: $0)) } }

    /// Opens a tour at the stop to carry on from, playing.
    func play(_ tour: Tour) {
        guard let stop = tour.stops.indices.contains(progress(in: tour.id).stop) ? tour.stops[progress(in: tour.id).stop] : nil else { return }
        openingStop = (tour.id, stop.id)
        path = [tour.id]
    }
}

// MARK: Art

/// The streets under a tour in its ticket's colours, with the walk and its stops drawn over them.
struct TicketArt: View {
    @Environment(Store.self) private var store
    @Environment(\.displayScale) private var displayScale
    let tour: Tour?
    let color: TicketColor
    var progress = TourProgress.fresh
    let size: CGSize
    /// Room at the edges to keep the walk out of, such as under a toolbar.
    var insets = EdgeInsets()
    var detail = Detail.full
    @State private var made: (tour: String, map: PosterMap)?
    @State private var streets: UIImage?

    /// How much to draw at this size.
    nonisolated enum Detail: Sendable { case full, small, tiny }

    private struct Drawing: Equatable { let tour: String?; let stops: Int; let size: CGSize; let mayFetch: Bool; let saved: Bool; let color: TicketColor }

    var body: some View {
        let map = made.flatMap { $0.tour == tour?.id ? $0.map : nil } ?? tour.flatMap(Posters.shared.ready)
        color.paper.color
            .overlay { if let map, let streets = readyStreets(map) ?? streets { Image(uiImage: streets).resizable().transition(.opacity) } }
            .overlay { if let map { walk(map).id(map.stops) } }
            .frame(width: size.width, height: size.height)
            .clipped()
            .accessibilityHidden(true)
            .task(id: Drawing(tour: tour?.id, stops: tour?.stops.hashValue ?? 0, size: size, mayFetch: store.canDownload, saved: tour.map { store.downloaded[$0.id] != nil } ?? false, color: color)) {
                guard let tour, size.width > 1, size.height > 1 else { return }
                guard let made = await Posters.shared.map(for: tour, in: store.folderURL(tour.id), mayFetch: store.canDownload), !Task.isCancelled else { return }
                let image = await StreetImage.draw(made, key: key(tour, made), color: color, size: size, crop: made.crop(for: size, insets: insets), detail: detail, scale: displayScale)
                guard !Task.isCancelled else { return }
                let isNew = streets == nil && readyStreets(made) == nil
                withAnimation(isNew ? .easeOut(duration: 0.35) : nil) { (self.made, streets) = ((tour.id, made), image) }
            }
    }

    private func key(_ tour: Tour, _ map: PosterMap) -> String { "\(tour.id) \(map.stops.hashValue) \(map.isBare) \(color.paper.parts) \(size) \(insets.top) \(insets.bottom) \(detail)" }
    private func readyStreets(_ map: PosterMap) -> UIImage? { tour.flatMap { StreetImage.ready(key($0, map)) } }

    private func walk(_ map: PosterMap) -> some View {
        Canvas { context, size in
            WalkDrawing(map: map, color: color, progress: progress, detail: detail, crop: map.crop(for: size, insets: insets)).draw(in: context, size: size)
        }
    }
}

nonisolated extension PosterMap {
    /// Nothing but the stops, as when there's been no connection to fetch streets.
    var isBare: Bool { major.isEmpty && street.isEmpty && path.isEmpty && water.isEmpty && park.isEmpty }
}

/// The streets as a picture, drawn once for each size.
private nonisolated enum StreetImage {
    // NSCache may be used from any thread.
    nonisolated(unsafe) private static let cache = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 90_000_000; return c }()

    static func ready(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    static func draw(_ map: PosterMap, key: String, color: TicketColor, size: CGSize, crop: CGRect, detail: TicketArt.Detail, scale: CGFloat) async -> UIImage? {
        if let hit = ready(key) { return hit }
        let image = await Task.detached(priority: .userInitiated) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).image { picture in
                let context = picture.cgContext
                context.setFillColor(UIColor(color.paper).cgColor)
                context.fill(CGRect(origin: .zero, size: size))
                let zoom = size.width / crop.width
                context.scaleBy(x: zoom, y: zoom)
                context.translateBy(x: -crop.minX, y: -crop.minY)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                func fill(_ lines: PosterMap.Lines, _ rgb: RGB) {
                    context.setFillColor(UIColor(rgb).cgColor)
                    context.addPath(lines.path(closed: true))
                    context.fillPath()
                }
                func stroke(_ lines: PosterMap.Lines, _ rgb: RGB, _ width: Double, _ alpha: Double = 1) {
                    context.setStrokeColor(UIColor(rgb).withAlphaComponent(alpha).cgColor)
                    context.setLineWidth(width)
                    context.addPath(lines.path())
                    context.strokePath()
                }
                fill(map.park, color.park)
                fill(map.water, color.water)
                // Streets stay legible in proportion: a whole region's roads are thinner than a few blocks'.
                let weight = map.metersPerPoint > 25 ? 0.5 : map.metersPerPoint > 12 ? 0.7 : 1
                if detail != .tiny {
                    if detail == .full { fill(map.building, color.building) }
                    stroke(map.path, color.street, 1.1, 0.45)
                    stroke(map.street, color.street, (detail == .full ? 3 : 3.5) * weight)
                }
                stroke(map.major, color.street, 6 * weight)
            }
        }.value
        cache.setObject(image, forKey: key as NSString, cost: Int(size.width * size.height * scale * scale * 4))
        return image
    }
}

/// The walk: a line that's solid where you've been and dotted where you're going, and a disc for every stop.
private struct WalkDrawing {
    let map: PosterMap
    let color: TicketColor
    let progress: TourProgress
    let detail: TicketArt.Detail
    let crop: CGRect

    func draw(in context: GraphicsContext, size: CGSize) {
        let zoom = size.width / crop.width
        func place(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - crop.minX) * zoom, y: (p.y - crop.minY) * zoom) }
        let current: Int? = if case .at(let i) = progress, i > 0 { i } else { nil }
        let walk = color.walk.color, land = color.paper.color
        let width = switch detail { case .full: 7.0; case .small: 4.5; case .tiny: 2.4 }

        // Everything within a step or two, such as inside one building: one mark for the lot.
        let spread = map.stops.map(place).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        if spread.isNull { return }
        if max(spread.width, spread.height) < (detail == .full ? 26 : 12) {
            let r = switch detail { case .full: 24.0; case .small: 11.0; case .tiny: 4.0 }
            let center = CGPoint(x: spread.midX, y: spread.midY)
            disc(context, center, r + width / 2, land)
            disc(context, center, r, color.isPale ? walk : color.ahead.color, rim: walk, rimWidth: width / 2)
            if detail != .tiny {
                context.draw(Text(Image(systemName: "headphones")).font(.system(size: r * 0.95, weight: .bold)).foregroundStyle(.white), at: center)
            }
            return
        }

        let legs = map.legs.map { $0.map(place) }
        for leg in legs { context.stroke(line(leg), with: .color(land), style: StrokeStyle(lineWidth: width * 1.85, lineCap: .round, lineJoin: .round)) }
        for (i, leg) in legs.enumerated() {
            let ahead = current.map { i >= $0 } ?? false
            context.stroke(line(leg), with: .color(walk), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: ahead ? [0.01, width * 1.7] : []))
        }
        guard detail != .tiny else { return }

        let count = map.stops.count
        let radius = detail == .small ? 4.0 : count <= 9 ? 14.0 : count <= 16 ? 11.5 : 5.0
        let isNumbered = radius > 10
        func reach(_ i: Int) -> Double { i == current ? (detail == .small ? 6 : 19) : detail == .small && (i == 0 || i == count - 1) ? 5.5 : radius }
        var spots = map.stops.map(place)
        if isNumbered { spots = apart(spots, size: reach, in: CGRect(origin: .zero, size: size)) }
        for i in Array(spots.indices).filter({ $0 != current }) + [current].compactMap(\.self) {
            let p = spots[i], r = reach(i), isNow = i == current, isPast = i < current ?? 0
            let face = isPast ? walk : isNow ? color.ahead.color : color.isPale ? .white : color.ahead.color
            disc(context, p, r + 3, land)
            disc(context, p, r, face, rim: isNow ? .white : walk, rimWidth: detail == .small ? 1.8 : 3)
            guard isNumbered || (isNow && detail == .full) else { continue }
            let label: Color = isNow ? .white : isPast ? (color.isPale ? .white : color.ahead.color) : (color.isPale ? color.ahead.color : .white)
            context.draw(Text(i + 1, format: .number).font(.system(size: r, weight: .heavy)).foregroundStyle(label), at: p)
        }
    }

    private func disc(_ context: GraphicsContext, _ p: CGPoint, _ r: Double, _ fill: Color, rim: Color? = nil, rimWidth: Double = 0) {
        let circle = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        context.fill(circle, with: .color(fill))
        if let rim { context.stroke(circle, with: .color(rim), lineWidth: rimWidth) }
    }

    private func line(_ points: [CGPoint]) -> Path { Path { $0.addLines(points) } }

    /// Moves discs that would cover each other just far enough apart.
    private func apart(_ points: [CGPoint], size: (Int) -> Double, in frame: CGRect) -> [CGPoint] {
        var spots = points
        for _ in 0..<60 {
            var moved = false
            for a in spots.indices {
                for b in spots.indices where b > a {
                    let need = size(a) + size(b) + 3
                    var dx = spots[b].x - spots[a].x, dy = spots[b].y - spots[a].y, d = hypot(dx, dy)
                    guard d < need else { continue }
                    if d < 0.1 { (dx, dy, d) = (cos(Double(b)), sin(Double(b)), 1) }
                    let push = (need - min(d, need - 0.5)) / 2 / d
                    spots[a].x -= dx * push; spots[a].y -= dy * push
                    spots[b].x += dx * push; spots[b].y += dy * push
                    moved = true
                }
            }
            if !moved { break }
        }
        return spots.enumerated().map { i, p in
            let r = size(i) + 4
            return CGPoint(x: min(max(p.x, frame.minX + r), frame.maxX - r), y: min(max(p.y, frame.minY + r), frame.maxY - r))
        }
    }
}

// MARK: Tickets

/// A tour as a poster: the walk, then the stub with its name, where to begin and a button to do it.
struct BigTicket: View {
    @Environment(Store.self) private var store
    @ScaledMetric(relativeTo: .title) private var stubHeight = 158
    let listing: Listing
    let size: CGSize
    /// "5 min walk", from where you are.
    var distance: String?

    private var tour: Tour? { store.shown(listing.id) }
    private var stub: Double { min(stubHeight, size.height * 0.5) }

    var body: some View {
        let tour = tour, color = TicketColor.of(listing.id, accent: tour?.accentColor), progress = store.progress(in: listing.id)
        VStack(spacing: 0) {
            TicketArt(tour: tour, color: color, progress: progress, size: CGSize(width: size.width, height: max(1, size.height - stub)))
            VStack(alignment: .leading, spacing: 0) {
                Text(tour?.title ?? listing.title)
                    .font(.ticket(31)).tracking(-0.9).lineSpacing(-3).lineLimit(2).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let tour, tour.stops.indices.contains(progress.stop) { Text(tour.stops[progress.stop].title).font(.ticket(17, .semibold, like: .headline)) }
                        TicketStatus(listing: listing, progress: progress, distance: distance).font(.ticket(15, .regular, like: .subheadline))
                    }
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: PlayDisc.size, height: PlayDisc.size) // where the play button goes
                }
            }
            .padding(EdgeInsets(top: 14, leading: 24, bottom: 22, trailing: 20))
            .frame(height: stub)
            .overlay(alignment: .top) { Perforation().padding(.horizontal, 24).offset(y: -1) }
        }
        .foregroundStyle(color.ink.color)
        .multilineTextAlignment(.leading)
        .frame(width: size.width, height: size.height)
        .background(color.paper.color)
        .clipShape(TicketShape(stub: stub))
        .overlay(alignment: .topTrailing) { if store.downloads[listing.id] != nil { DownloadBadge(id: listing.id).padding(14) } }
        .contentShape(.rect)
    }
}

/// Begins a tour from its ticket, or carries on with it. It sits over the ticket, which opens the tour's page.
struct PlayDisc: View {
    @Environment(Store.self) private var store
    static let size = 66.0
    let id: String

    var body: some View {
        if let tour = store.shown(id), !tour.stops.isEmpty {
            let color = tour.ticket, progress = store.progress(in: id)
            Button { store.play(tour) } label: {
                Image(systemName: "play.fill").font(.system(size: 26))
                    .foregroundStyle(color.paper.color)
                    .frame(width: PlayDisc.size, height: PlayDisc.size)
                    .background(color.ink.color, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(progress == .fresh || progress == .finished ? Text("Start Tour") : Text("Pick up where you left off: \(tour.title), stop \(progress.stop + 1) of \(tour.stops.count)"))
            .padding(EdgeInsets(top: 0, leading: 0, bottom: 22, trailing: 20))
        }
    }
}

/// "Stop 2 of 6, 5 min walk", "3 stops" or a tick and "Finished".
struct TicketStatus: View {
    let listing: Listing
    let progress: TourProgress
    var distance: String?

    var body: some View {
        switch progress {
        case .finished: HStack(spacing: 4) { Image(systemName: "checkmark").fontWeight(.bold).imageScale(.small); Text("Finished") }
        case .at(let i): joined(String(localized: "Stop \(i + 1) of \(listing.stopCount)"))
        case .fresh: joined(String(localized: "\(listing.stopCount) stops"))
        }
    }

    private func joined(_ status: String) -> Text { Text([status, distance].compactMap(\.self), format: .list(type: .and, width: .narrow)) }
}

/// A tour in the grid of all of them.
struct SmallTicket: View {
    @Environment(Store.self) private var store
    @ScaledMetric(relativeTo: .subheadline) private var stub = 74
    let id: String
    let title: String
    let listing: Listing?
    /// In place of how far you've got.
    var note: String?

    var body: some View {
        let tour = store.shown(id), color = TicketColor.of(id, accent: tour?.accentColor), progress = store.progress(in: id)
        VStack(spacing: 0) {
            GeometryReader { g in TicketArt(tour: tour, color: color, progress: progress, size: g.size, detail: .small) }
                .aspectRatio(118 / 108, contentMode: .fit)
            VStack(alignment: .leading, spacing: 2) {
                Text(tour?.title ?? title).font(.ticket(14.5, .bold, like: .subheadline)).tracking(-0.3).lineSpacing(-1.5).lineLimit(2).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Group { if let note { Text(note) } else if let listing = tour?.listing ?? listing { TicketStatus(listing: listing, progress: progress) } }
                    .font(.ticket(12.5, .medium, like: .footnote)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 9, leading: 11, bottom: 9, trailing: 8))
            .frame(height: stub)
            .overlay(alignment: .top) { Perforation(dot: 1.5).padding(.horizontal, 12).offset(y: -0.75) }
        }
        .foregroundStyle(color.ink.color)
        .multilineTextAlignment(.leading)
        .background(color.paper.color)
        .clipShape(TicketShape(corner: 13, notch: 6, stub: stub))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A stop to play, as a ticket lying down: its number and name, then the part that tears off to begin.
struct StopTicket: View {
    let number: Int
    let title: String
    let detail: String
    let color: TicketColor
    /// Keeps every card the same height, for swiping between them.
    var isEven = false

    var body: some View {
        HStack(spacing: 14) {
            Text(number, format: .number).font(.system(size: 16, weight: .heavy))
                .foregroundStyle(color.paper.color)
                .frame(width: 34, height: 34)
                .background(color.ink.color, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ticket(17, .bold, like: .headline)).lineLimit(2, reservesSpace: isEven)
                Text(detail).font(.subheadline).opacity(0.85).lineLimit(isEven ? 2 : 1, reservesSpace: isEven)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "play.fill").font(.title2).frame(width: 44).padding(.leading, 14)
        }
        .padding(.vertical, 16).padding(.leading, 16).padding(.trailing, 14)
        .multilineTextAlignment(.leading)
        .foregroundStyle(color.ink.color)
        .background(color.paper.color)
        .overlay(alignment: .trailing) { Perforation(down: true).padding(.vertical, 14).padding(.trailing, 71) }
        .clipShape(TicketShape(corner: 20, notch: 9, stub: 72, lying: true))
        .contentShape(.rect)
    }
}

/// Three tickets held like a hand of cards, for screens about tours in general.
struct TicketFan: View {
    let symbol: String

    var body: some View {
        ZStack {
            card(TicketColor.all[1], angle: -13, x: -58, y: 10)
            card(TicketColor.all[2], angle: 13, x: 58, y: 10)
            card(TicketColor.all[0], angle: 0, x: 0, y: 0, symbol: symbol)
        }
        .frame(height: 210)
        .accessibilityHidden(true)
    }

    private func card(_ color: TicketColor, angle: Double, x: Double, y: Double, symbol: String? = nil) -> some View {
        VStack(spacing: 0) {
            Canvas { context, size in
                // A few made-up blocks, and a walk through them.
                var streets = Path()
                for i in -2..<6 {
                    let d = Double(i) * 30
                    streets.move(to: CGPoint(x: d, y: -10)); streets.addLine(to: CGPoint(x: d + 44, y: 150))
                    streets.move(to: CGPoint(x: -10, y: d + 24)); streets.addLine(to: CGPoint(x: 140, y: d - 14))
                }
                context.stroke(streets, with: .color(color.street.color), lineWidth: 3)
                guard symbol == nil else { return }
                let walk = Path { $0.addLines([CGPoint(x: 26, y: 100), CGPoint(x: 45, y: 74), CGPoint(x: 62, y: 70), CGPoint(x: 54, y: 41), CGPoint(x: 91, y: 32)]) }
                context.stroke(walk, with: .color(color.paper.color), style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                context.stroke(walk, with: .color(color.walk.color), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            .overlay {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 30, weight: .bold)).foregroundStyle(color.paper.color)
                        .frame(width: 70, height: 70).background(color.ink.color, in: .circle)
                }
            }
            .frame(height: 124)
            Color.clear.frame(height: 56).overlay(alignment: .top) { Perforation().padding(.horizontal, 14) }
        }
        .foregroundStyle(color.ink.color)
        .frame(width: 124)
        .background(color.paper.color)
        .clipShape(TicketShape(corner: 15, notch: 7, stub: 56))
        .shadow(color: .black.opacity(0.16), radius: 9, y: 5)
        .rotationEffect(.degrees(angle))
        .offset(x: x, y: y)
    }
}
