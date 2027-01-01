import SwiftUI

/// A tour's two colours, paper and line, which its ticket, buttons and links are printed in. Its pages are the same plain paper as the rest of the app.
/// White is a third with two jobs: words and buttons on dark paper, and the stop you're at. The walk, the
/// other stops and the row of dots are always in the line's colour.
nonisolated struct TicketColor: Equatable, Sendable {
    let paper: RGB
    /// The walk and its stops, and links on a pale tour's pages.
    let line: RGB
    /// Words and buttons: white on dark paper, and nearly black on the rest.
    let ink: RGB
    /// A second shade of the paper, for parks.
    let shade: RGB

    /// Every ticket is one of these. The colour a tour's maker chose only says which, as most makers choose
    /// a muted red or brown and their tours would all look alike.
    static let all: [TicketColor] = [
        .init("#ff4f2e", "#3b0f5c", "#3a0a00", "#c22c10"), .init("#1c3f94", "#ffb8d2", "#ffffff", "#3b66c9"),
        .init("#ffd23d", "#0f6b4f", "#2d2100", "#f0a800"), .init("#ffc2d9", "#0f6b4f", "#4a0320", "#f58bb2"),
        .init("#0f5e55", "#ffcf4a", "#ffffff", "#2f8a7d"), .init("#f08a24", "#12256b", "#3a1100", "#ffb765"),
        .init("#8fdcf0", "#c4300c", "#04263f", "#4bb4d8"), .init("#5b2fb8", "#ffd23d", "#ffffff", "#8558e0"),
        .init("#efe3cf", "#c2410c", "#33241a", "#d3bd99"), .init("#db2c18", "#ffe3a3", "#ffffff", "#ff8066"),
        .init("#cfe0a5", "#8a1f63", "#1d3010", "#9dbb63"), .init("#f6b9a3", "#0b5c63", "#48120a", "#e98a6d"),
    ]
    /// For the ticket that isn't a tour yet, and anywhere no tour is meant.
    static let plain = TicketColor("#1d1a18", "#f4f1ec", "#f4f1ec", "#4a443e")

    private init(_ paper: String, _ line: String, _ ink: String, _ shade: String) {
        (self.paper, self.line, self.ink, self.shade) = (RGB(hex: paper)!, RGB(hex: line)!, RGB(hex: ink)!, RGB(hex: shade)!)
    }

    /// Pale enough that streets are nearly white on it.
    var isPale: Bool { paper.luminance > 0.45 }
    var inkIsLight: Bool { ink.luminance > 0.5 }

    // The art's own shades.
    var street: RGB { paper.mixed(with: .white, isPale ? 0.72 : 0.3) }
    var park: RGB { paper.mixed(with: shade, isPale ? 0.55 : 0.42) }
    var water: RGB { isPale ? shade.mixed(with: ink, 0.12) : paper.mixed(with: .black, 0.3) }
    var building: RGB { paper.mixed(with: isPale ? shade : .black, isPale ? 0.3 : 0.1) }
    /// The number of the stop you're at, on white.
    var numeral: RGB { inkIsLight ? paper.mixed(with: .black, 0.62) : ink }

    /// For links and numbers on a page. The app makes it stand out in light and dark.
    var accent: RGB { isPale ? line : paper }

    // MARK: Which tour gets which

    /// Which of `all` each tour has, and the colour its maker had chosen when it was given.
    private struct Given: Codable { let pair: Int; let accent: String? }
    @MainActor private static var given: [String: Given] =
        UserDefaults.standard.data(forKey: "ticketPairs").flatMap { try? JSONDecoder().decode([String: Given].self, from: $0) } ?? [:]

    /// Gives each new tour colours, and any whose maker has chosen another colour since. The rest keep theirs.
    @MainActor static func give(to tours: [(id: String, accent: String?)]) {
        let new = tours.filter { tour in given[tour.id].map { $0.accent != tour.accent } ?? true }
        guard !new.isEmpty else { return }
        for tour in new { given[tour.id] = nil }
        let accents = new.map { $0.accent.flatMap(RGB.init(hex:)) }
        for (tour, pair) in zip(new, choose(for: accents, used: given.values.map(\.pair))) { given[tour.id] = Given(pair: pair, accent: tour.accent) }
        if let data = try? JSONEncoder().encode(given) { UserDefaults.standard.set(data, forKey: "ticketPairs") }
    }

    /// The nearest pair to each colour, best matches first, using every pair before any is used again.
    /// A colour that's exactly a ticket's own always gets that ticket.
    static func choose(for accents: [RGB?], used: [Int]) -> [Int] {
        var uses = Dictionary(grouping: used, by: \.self).mapValues(\.count)
        var chosen = accents.map { accent in all.firstIndex { $0.paper == accent } }
        for case let i? in chosen { uses[i, default: 0] += 1 }
        while chosen.contains(nil) {
            let least = all.indices.map { uses[$0] ?? 0 }.min()!, free = all.indices.filter { (uses[$0] ?? 0) == least }
            var best = (tour: 0, pair: 0, apart: Double.infinity)
            for (tour, accent) in accents.enumerated() where chosen[tour] == nil {
                for pair in free {
                    // Tours without a colour wait for the others, then take what's left in order.
                    let apart = accent.map { $0.apart(from: all[pair].paper) } ?? 100 + Double(pair)
                    if apart < best.apart { best = (tour, pair, apart) }
                }
            }
            chosen[best.tour] = best.pair
            uses[best.pair, default: 0] += 1
        }
        return chosen.map { $0! }
    }

    /// A tour that hasn't been given colours, such as one not in the library, has the nearest to its maker's.
    @MainActor static func of(_ id: String, accent: String?) -> TicketColor {
        if let pair = given[id]?.pair, all.indices.contains(pair) { return all[pair] }
        if let rgb = accent.flatMap(RGB.init(hex:)) { return all.min { rgb.apart(from: $0.paper) < rgb.apart(from: $1.paper) }! }
        return all[id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF } % all.count]
    }
}

nonisolated extension RGB {
    func contrast(with other: RGB) -> Double { (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05) }

    /// How different two colours look, going mostly by hue so that a muted one still finds its bright match. Greys go by lightness.
    func apart(from other: RGB) -> Double {
        let a = lab, b = other.lab, vivid = min(1, min(hypot(a.1, a.2), hypot(b.1, b.2)) / 0.05)
        var turn = abs(atan2(a.2, a.1) - atan2(b.2, b.1))
        if turn > .pi { turn = 2 * .pi - turn }
        return turn * vivid + (1 - vivid) * 0.6 + 0.8 * abs(a.0 - b.0)
    }

    /// Lightness, and how far towards red from green and yellow from blue, evenly spaced to the eye (Oklab).
    private var lab: (Double, Double, Double) {
        let c = parts.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let l = cbrt(0.4122 * c[0] + 0.5363 * c[1] + 0.0515 * c[2]), m = cbrt(0.2119 * c[0] + 0.6807 * c[1] + 0.1074 * c[2]), s = cbrt(0.0883 * c[0] + 0.2817 * c[1] + 0.63 * c[2])
        return (0.2105 * l + 0.7936 * m - 0.0041 * s, 1.978 * l - 2.4286 * m + 0.4506 * s, 0.0259 * l + 0.7828 * m - 0.8087 * s)
    }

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

extension Color {
    init(light: RGB, dark: RGB) {
        let light = UIColor(light), dark = UIColor(dark)
        self.init(uiColor: UIColor { @Sendable in $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Every page, whichever tour it's about, so the colour comes from the tickets.
    static let paper = Color(light: RGB(hex: "#f4f1ec")!, dark: RGB(hex: "#141210")!)
    static let panel = Color(light: RGB(hex: "#fffdfa")!, dark: RGB(hex: "#231f1c")!)
    static let ink = Color(light: RGB(hex: "#1d1a18")!, dark: RGB(hex: "#f4f1ec")!)
    /// Words that matter less, still easy to read on the paper.
    static let soft = Color(light: RGB(hex: "#6b645e")!, dark: RGB(hex: "#b0a79e")!)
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
            .font(.headline)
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

    /// The stop you're at, once you're past the first.
    var here: Int? { if case .at(let i) = self, i > 0 { i } else { nil } }

    /// How a stop is drawn on a ticket or a map: filled in once you've been, white where you are, and a ring until then.
    enum Mark { case been, here, ahead }
    func mark(_ i: Int) -> Mark { i == here ? .here : i < here ?? 0 ? .been : .ahead }
}

extension TourProgress.Mark {
    func face(_ color: TicketColor) -> RGB { switch self { case .been: color.line; case .here: .white; case .ahead: color.paper } }
    func number(_ color: TicketColor) -> RGB { switch self { case .been: color.paper; case .here: color.numeral; case .ahead: color.line } }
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
    /// The side the ticket tears along, when a photo of the stop you're at belongs on it.
    var photoTear: Edge?
    @State private var made: (tour: String, map: PosterMap)?
    @State private var streets: UIImage?

    /// How much to draw at this size.
    nonisolated enum Detail: Sendable { case full, small, tiny }

    private struct Drawing: Equatable { let tour: String?; let stops: Int; let size: CGSize; let mayFetch: Bool; let saved: Bool; let color: TicketColor; let photo: URL?; let stop: Int }

    var body: some View {
        let map = made.flatMap { $0.tour == tour?.id ? $0.map : nil } ?? tour.flatMap(Posters.shared.ready)
        let view = map.map(placement)
        color.paper.color
            .overlay { if let map, let view, let streets = readyStreets(map, view.crop) ?? streets { Image(uiImage: streets).resizable().transition(.opacity) } }
            .overlay { if let map, let view { walk(map, view).id(map.stops) } }
            .overlay { if let spot = view?.photo, let photoURL { picture(photoURL, spot) } }
            .frame(width: size.width, height: size.height)
            .clipped()
            .accessibilityHidden(true)
            .task(id: Drawing(tour: tour?.id, stops: tour?.stops.hashValue ?? 0, size: size, mayFetch: store.canDownload, saved: tour.map { store.downloaded[$0.id] != nil } ?? false, color: color, photo: photoURL, stop: progress.stop)) {
                guard let tour, size.width > 1, size.height > 1 else { return }
                guard let made = await Posters.shared.map(for: tour, in: store.folderURL(tour.id), mayFetch: store.canDownload), !Task.isCancelled else { return }
                let crop = placement(made).crop
                let image = await StreetImage.draw(made, key: key(tour, made, crop), color: color, size: size, crop: crop, detail: detail, scale: displayScale)
                guard !Task.isCancelled else { return }
                let isNew = streets == nil && readyStreets(made, crop) == nil
                withAnimation(isNew ? .easeOut(duration: 0.35) : nil) { (self.made, streets) = ((tour.id, made), image) }
            }
    }

    private func key(_ tour: Tour, _ map: PosterMap, _ crop: CGRect) -> String { "\(tour.id) \(map.stops.hashValue) \(map.isBare) \(color.paper.parts) \(size) \(crop) \(detail)" }
    private func readyStreets(_ map: PosterMap, _ crop: CGRect) -> UIImage? { tour.flatMap { StreetImage.ready(key($0, map, crop)) } }

    /// A photo of the stop you're at, or the tour's cover where that stop has none.
    private var photoURL: URL? {
        guard photoTear != nil, let tour, tour.stops.indices.contains(progress.stop) else { return nil }
        return (tour.stops[progress.stop].images.first ?? tour.cover).map { store.url(for: $0, in: tour.id) }
    }

    /// The part of the map to show, and where the photo goes on it.
    private func placement(_ map: PosterMap) -> (crop: CGRect, photo: PhotoSpot?) {
        guard let photoTear, photoURL != nil, size.width > 60, size.height > 60 else { return (map.crop(for: size, insets: insets), nil) }
        return PhotoSpot.place(on: map, size: size, tear: photoTear, detail: detail, progress: progress)
    }

    private func picture(_ url: URL, _ spot: PhotoSpot) -> some View {
        MediaImage(url: url, maxPixels: 600)
            .background(color.park.color)
            .frame(width: spot.radius * 2, height: spot.radius * 2)
            .clipShape(.circle)
            .background { Circle().fill(color.line.color).padding(-PhotoSpot.rim(detail)) }
            .background { Circle().fill(color.paper.color).padding(-PhotoSpot.ring(detail)) }
            // A small ticket's stops have no numbers, so the photo says which one it is.
            .overlay {
                if detail == .small {
                    Text(progress.stop + 1, format: .number).font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(color.paper.color)
                        .frame(width: 20, height: 20).background(color.line.color, in: .circle)
                        .padding(2).background(color.paper.color, in: .circle)
                        .offset(x: spot.radius * 0.7, y: spot.radius * 0.7)
                }
            }
            .position(spot.center)
    }

    private func walk(_ map: PosterMap, _ place: (crop: CGRect, photo: PhotoSpot?)) -> some View {
        Canvas { context, size in
            WalkDrawing(map: map, color: color, progress: progress, detail: detail, crop: place.crop, photo: place.photo).draw(in: context, size: size)
        }
    }
}

/// Where a round photo goes on a ticket: the largest clear spot, off the walk and away from the edges.
struct PhotoSpot: Equatable {
    var center: CGPoint
    var radius: Double

    /// The line around the photo, and then the paper around that.
    static func rim(_ detail: TicketArt.Detail) -> Double { detail == .full ? 3.5 : 2.5 }
    static func ring(_ detail: TicketArt.Detail) -> Double { detail == .full ? 6.5 : 4.5 }

    private static var found: [String: (crop: CGRect, photo: PhotoSpot?)] = [:]

    /// Tries the walk in the middle and pushed to each side, and keeps whichever leaves the most room.
    static func place(on map: PosterMap, size: CGSize, tear: Edge, detail: TicketArt.Detail, progress: TourProgress) -> (crop: CGRect, photo: PhotoSpot?) {
        let key = "\(map.stops.hashValue) \(map.legs.hashValue) \(size) \(tear) \(detail) \(progress)"
        if let hit = found[key] { return hit }
        let across = size.width * 0.42, down = size.height * 0.42
        let sides = [EdgeInsets(top: 0, leading: 0, bottom: down, trailing: 0), EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: across), EdgeInsets(),
                     EdgeInsets(top: 0, leading: across, bottom: 0, trailing: 0), EdgeInsets(top: down, leading: 0, bottom: 0, trailing: 0)]
        var best: (crop: CGRect, photo: PhotoSpot, score: Double)?
        for side in sides {
            let crop = map.crop(for: size, insets: side)
            let walk = WalkDrawing(map: map, color: .plain, progress: progress, detail: detail, crop: crop, photo: PhotoSpot(center: .zero, radius: 0))
            guard let (spot, score) = find(around: walk.obstacles(in: size), from: progress.stop, size: size, tear: tear, detail: detail) else { continue }
            if score > (best?.score ?? -.infinity) { best = (crop, spot, score) }
        }
        let result = best.map { ($0.crop, Optional($0.photo)) } ?? (map.crop(for: size), nil)
        if found.count > 300 { found.removeAll() }
        found[key] = result
        return result
    }

    /// The best spot around a walk's line and stops, each a point and how far it reaches.
    static func find(around walk: (line: [(CGPoint, Double)], stops: [(CGPoint, Double)]), from stop: Int, size: CGSize, tear: Edge, detail: TicketArt.Detail) -> (PhotoSpot, score: Double)? {
        let isFull = detail == .full, ring = Self.ring(detail), gap = isFull ? 8.0 : 4.0, step = isFull ? 9.0 : 5.0
        let largest = min(size.width, size.height) * (isFull ? 0.275 : 0.29), smallest = largest * 0.6
        // More room beside the dots it tears along than at the other edges.
        func margin(_ edge: Edge) -> Double { ring + (edge == tear ? (isFull ? 16 : 11) : (isFull ? 10 : 7)) }
        let things = walk.line + walk.stops, start = walk.stops.indices.contains(stop) ? walk.stops[stop].0 : nil
        var best: (PhotoSpot, score: Double)?
        for x in stride(from: margin(.leading) + smallest, through: size.width - margin(.trailing) - smallest, by: step) {
            for y in stride(from: margin(.top) + smallest, through: size.height - margin(.bottom) - smallest, by: step) {
                let edges = min(x - margin(.leading), size.width - margin(.trailing) - x, y - margin(.top), size.height - margin(.bottom) - y)
                var room = min(edges, largest)
                for (p, reach) in things { room = min(room, hypot(p.x - x, p.y - y) - reach - gap - ring) }
                // Where the walk leaves no room, the photo covers as little of it as it can.
                let radius = max(room, smallest)
                var score = room + y / size.height * 4
                if isFull, let start {
                    score -= hypot(start.x - x, start.y - y) * 0.03
                    // The line to its stop shouldn't run through another.
                    for (i, other) in walk.stops.enumerated() where i != stop && away(other.0, from: start, to: CGPoint(x: x, y: y)) < other.1 { score -= 12 }
                }
                if score > (best?.score ?? -.infinity) { best = (PhotoSpot(center: CGPoint(x: x, y: y), radius: radius), score) }
            }
        }
        return best
    }

    /// How far a point is from a line between two others.
    private static func away(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y, long = dx * dx + dy * dy
        let t = long == 0 ? 0 : min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / long, 0), 1)
        return hypot(a.x + dx * t - p.x, a.y + dy * t - p.y)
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

/// The part of a walk you haven't done yet, as dots evenly spaced from one stop to the next.
nonisolated enum WalkDots {
    /// Where the dots go along a path, keeping clear of the stops, so none is cut off by a number.
    static func along(_ path: [CGPoint], clearOf discs: [(center: CGPoint, radius: Double)], every gap: Double) -> [CGPoint] {
        var points: [CGPoint] = []
        for (a, b) in zip(path, path.dropFirst()) {
            let steps = max(1, hypot(b.x - a.x, b.y - a.y).rounded(.up))
            points += (0..<Int(steps)).map { let t = Double($0) / steps; return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        }
        if let end = path.last { points.append(end) }
        // Each stretch between stops is spaced on its own, so it begins and ends with a whole dot.
        return points.split { p in discs.contains { hypot(p.x - $0.center.x, p.y - $0.center.y) < $0.radius } }.flatMap { stretch in
            let stretch = Array(stretch)
            var far = [0.0]
            for (a, b) in zip(stretch, stretch.dropFirst()) { far.append(far[far.count - 1] + hypot(b.x - a.x, b.y - a.y)) }
            let length = far[far.count - 1], count = Int((length / gap).rounded())
            if count == 0 { return [stretch[stretch.count / 2]] }
            return (0...count).map { i in
                let at = length * Double(i) / Double(count)
                return stretch[far.firstIndex { $0 >= at - 0.001 } ?? stretch.count - 1]
            }
        }
    }
}

/// The walk: a line that's solid where you've been and dotted where you're going, and a disc for every stop.
private struct WalkDrawing {
    let map: PosterMap
    let color: TicketColor
    let progress: TourProgress
    let detail: TicketArt.Detail
    let crop: CGRect
    /// The photo of the stop you're at, which that stop is joined to.
    var photo: PhotoSpot?

    private var current: Int? { progress.here }
    private var count: Int { map.stops.count }
    private var width: Double { switch detail { case .full: 7; case .small: 4.5; case .tiny: 2.4 } }
    private var radius: Double { detail == .small ? 4 : count <= 9 ? 14 : count <= 16 ? 11.5 : 5 }
    private var isNumbered: Bool { radius > 10 }

    private func reach(_ i: Int) -> Double {
        if i == current { return detail == .small ? 6 : 19 }
        if photo != nil, i == progress.stop { return detail == .small ? 5.5 : 17 }
        return detail == .small && (i == 0 || i == count - 1) ? 5.5 : radius
    }

    private func place(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        let zoom = size.width / crop.width
        return CGPoint(x: (p.x - crop.minX) * zoom, y: (p.y - crop.minY) * zoom)
    }

    /// Every stop within a step or two, such as inside one building.
    private func isOneMark(_ spread: CGRect) -> Bool { max(spread.width, spread.height) < (detail == .full ? 26 : 12) }

    /// Where each stop's disc goes.
    private func spots(in size: CGSize) -> [CGPoint] {
        let spots = map.stops.map { place($0, size) }
        return isNumbered ? apart(spots, size: reach, in: CGRect(origin: .zero, size: size)) : spots
    }

    /// What a photo has to keep clear of: points along the walk, and the stops.
    func obstacles(in size: CGSize) -> (line: [(CGPoint, Double)], stops: [(CGPoint, Double)]) {
        let points = map.stops.map { place($0, size) }, spread = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        if spread.isNull { return ([], []) }
        if isOneMark(spread) { return ([], [(CGPoint(x: spread.midX, y: spread.midY), detail == .full ? 28 : 14)]) }
        var line: [(CGPoint, Double)] = []
        for leg in map.legs.map({ $0.map { place($0, size) } }) {
            for (a, b) in zip(leg, leg.dropFirst()) {
                let steps = max(1, (hypot(b.x - a.x, b.y - a.y) / 8).rounded(.up))
                for i in 0...Int(steps) { let t = Double(i) / steps; line.append((CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), width * 0.93)) }
            }
        }
        return (line, spots(in: size).enumerated().map { ($1, reach($0) + 3) })
    }

    func draw(in context: GraphicsContext, size: CGSize) {
        func place(_ p: CGPoint) -> CGPoint { self.place(p, size) }
        let current = current
        let walk = color.line.color, land = color.paper.color

        // Everything within a step or two, such as inside one building: one mark for the lot.
        let spread = map.stops.map(place).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        if spread.isNull { return }
        if isOneMark(spread) {
            let r = switch detail { case .full: 24.0; case .small: 11.0; case .tiny: 4.0 }
            let center = CGPoint(x: spread.midX, y: spread.midY)
            disc(context, center, r + width / 2, land)
            disc(context, center, r, walk)
            if detail != .tiny {
                context.draw(Text(Image(systemName: "headphones")).font(.system(size: r * 0.95, weight: .bold)).foregroundStyle(land), at: center)
            }
            return
        }

        let legs = map.legs.map { $0.map(place) }, spots = self.spots(in: size)
        for leg in legs { context.stroke(line(leg), with: .color(land), style: StrokeStyle(lineWidth: width * 1.85, lineCap: .round, lineJoin: .round)) }
        for (i, leg) in legs.enumerated() {
            if let current, i >= current {
                let discs = detail == .tiny ? [] : spots.enumerated().map { (center: $1, radius: reach($0) + 3 + width / 2) }
                for dot in WalkDots.along(leg, clearOf: discs, every: width * 1.7) { disc(context, dot, width / 2, walk) }
            } else {
                context.stroke(line(leg), with: .color(walk), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        }
        guard detail != .tiny else { return }

        if let photo, detail == .full, spots.indices.contains(progress.stop) {
            let join = line([spots[progress.stop], photo.center])
            context.stroke(join, with: .color(land), style: StrokeStyle(lineWidth: 7.5, lineCap: .round))
            context.stroke(join, with: .color(walk), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        for i in Array(spots.indices).filter({ $0 != current }) + [current].compactMap(\.self) {
            let p = spots[i], r = reach(i), isNow = i == current, isPast = i < current ?? 0 || (photo != nil && !isNow && i == progress.stop)
            let face = isPast ? walk : isNow ? .white : land
            disc(context, p, r + 3, land)
            disc(context, p, r, face, rim: walk, rimWidth: detail == .small ? 1.8 : 3)
            guard isNumbered || (isNow && detail == .full) else { continue }
            let label = isNow ? color.numeral.color : isPast ? land : walk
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
    /// The map on the left and the stub on the right, where the screen is short.
    private var lying: Bool { size.width > size.height }
    private var stub: Double { lying ? size.width * 0.42 : min(stubHeight, size.height * 0.5) }

    var body: some View {
        let tour = tour, color = TicketColor.of(listing.id, accent: tour?.accentColor), progress = store.progress(in: listing.id)
        (lying ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))) {
            TicketArt(tour: tour, color: color, progress: progress, size: lying ? CGSize(width: size.width - stub, height: size.height) : CGSize(width: size.width, height: max(1, size.height - stub)),
                      photoTear: lying ? .trailing : .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text(tour?.title ?? listing.title)
                    .heading(.page).lineLimit(lying ? 4 : 2).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: lying ? .topLeading : .leading)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let tour, tour.stops.indices.contains(progress.stop) { Text(tour.stops[progress.stop].title).font(.headline).lineLimit(lying ? 2 : 1) }
                        TicketStatus(listing: listing, progress: progress, distance: distance).font(.subheadline).lineLimit(1)
                    }
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: PlayDisc.size, height: PlayDisc.size) // where the play button goes
                }
            }
            .padding(EdgeInsets(top: lying ? 52 : 14, leading: 24, bottom: 22, trailing: 24)) // below the download badge
            .frame(width: lying ? stub : nil, height: lying ? nil : stub)
            .overlay(alignment: lying ? .leading : .top) { Perforation(down: lying).foregroundStyle(color.line.color).padding(lying ? .vertical : .horizontal, 24).offset(x: lying ? -1 : 0, y: lying ? 0 : -1) }
        }
        .foregroundStyle(color.ink.color)
        .multilineTextAlignment(.leading)
        .frame(width: size.width, height: size.height)
        .background(color.paper.color)
        .clipShape(TicketShape(stub: stub, lying: lying))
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
            .accessibilityLabel(progress == .fresh || progress == .finished ? Text("Start tour") : Text("Pick up where you left off: \(tour.title), stop \(progress.stop + 1) of \(tour.stops.count)"))
            .padding(EdgeInsets(top: 0, leading: 0, bottom: 22, trailing: 24))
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

/// A tour among others from the same place, two to a row.
struct SmallTicket: View {
    @Environment(Store.self) private var store
    @ScaledMetric(relativeTo: .headline) private var stub = 90
    let id: String
    let title: String
    let listing: Listing?
    /// In place of how far you've got.
    var note: String?

    var body: some View {
        let tour = store.shown(id), color = TicketColor.of(id, accent: tour?.accentColor), progress = store.progress(in: id)
        VStack(spacing: 0) {
            GeometryReader { g in TicketArt(tour: tour, color: color, progress: progress, size: g.size, detail: .small, photoTear: .bottom) }
                .aspectRatio(181 / 162, contentMode: .fit)
            VStack(alignment: .leading, spacing: 2) {
                Text(tour?.title ?? title).heading(.card).lineLimit(2).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Group { if let note { Text(note) } else if let listing = tour?.listing ?? listing { TicketStatus(listing: listing, progress: progress) } }
                    .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 12, leading: 15, bottom: 12, trailing: 15))
            .frame(height: stub)
            .overlay(alignment: .top) { Perforation().foregroundStyle(color.line.color).padding(.horizontal, 18).offset(y: -1) }
        }
        .foregroundStyle(color.ink.color)
        .multilineTextAlignment(.leading)
        .background(color.paper.color)
        .clipShape(TicketShape(corner: 18, notch: 8, stub: stub))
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
        // The top of the number is level with the top of the title's capitals.
        HStack(alignment: .top, spacing: 14) {
            Text(number, format: .number).font(.system(size: 16, weight: .heavy))
                .foregroundStyle(color.paper.color)
                .frame(width: 34, height: 34)
                .background(color.ink.color, in: .circle)
            Group {
                if isEven {
                    // Room for two lines of each. A shorter title leaves its room to the words under it, not a gap between them.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "A\nA").heading(.card)
                        Text(verbatim: "A\nA").note()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .hidden()
                    .overlay(alignment: .topLeading) { words }
                } else { words.frame(maxWidth: .infinity, alignment: .leading) }
            }
            .alignmentGuide(.top) { let font = UIFont.heading(.card); return $0[.top] + font.ascender - font.capHeight }
        }
        .padding(.vertical, 16).padding(.leading, 16).padding(.trailing, 86)
        .overlay(alignment: .trailing) { Image(systemName: "play.fill").font(.title2).frame(width: 44).padding(.trailing, 14) }
        .multilineTextAlignment(.leading)
        .foregroundStyle(color.ink.color)
        .background(color.paper.color)
        .overlay(alignment: .trailing) { Perforation(down: true).foregroundStyle(color.line.color).padding(.vertical, 14).padding(.trailing, 71) }
        .clipShape(TicketShape(corner: 20, notch: 9, stub: 72, lying: true))
        .contentShape(.rect)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).heading(.card).lineLimit(2).layoutPriority(1)
            Text(detail).note().opacity(0.85).lineLimit(isEven ? 3 : 1)
        }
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
                context.stroke(walk, with: .color(color.line.color), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            .overlay {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 30, weight: .bold)).foregroundStyle(color.paper.color)
                        .frame(width: 70, height: 70).background(color.ink.color, in: .circle)
                }
            }
            .frame(height: 124)
            Color.clear.frame(height: 56).overlay(alignment: .top) { Perforation().foregroundStyle(color.line.color).padding(.horizontal, 14) }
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
