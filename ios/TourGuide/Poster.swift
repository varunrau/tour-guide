import CoreGraphics
import CoreLocation
import SwiftUI

/// The streets under a tour's walk, worked out once from OpenStreetMap tiles and kept: what a ticket's art is drawn from.
/// Measured in the points of a ticket's art, 322 by 430, with some ground to spare on every side.
nonisolated struct PosterMap: Codable, Sendable {
    /// Lines or outlines packed small: tenths of a point, with a marker between one and the next.
    struct Lines: Codable, Sendable {
        private var data = Data()
        var isEmpty: Bool { data.isEmpty }

        mutating func add(_ points: [CGPoint]) {
            guard points.count > 1 else { return }
            var packed: [Int16] = []
            packed.reserveCapacity(points.count * 2 + 1)
            for p in points {
                packed.append(Int16(max(-32000, min(32000, p.x * 10))))
                packed.append(Int16(max(-32000, min(32000, p.y * 10))))
            }
            packed.append(.min)
            packed.withUnsafeBytes { data.append(contentsOf: $0) }
        }

        func path(closed: Bool = false) -> CGPath {
            let path = CGMutablePath()
            data.withUnsafeBytes { raw in
                let values = raw.bindMemory(to: Int16.self)
                var i = 0, starting = true
                while i < values.count {
                    if values[i] == .min {
                        if closed { path.closeSubpath() }
                        starting = true
                        i += 1
                        continue
                    }
                    let p = CGPoint(x: Double(values[i]) / 10, y: Double(values[i + 1]) / 10)
                    if starting { path.move(to: p); starting = false } else { path.addLine(to: p) }
                    i += 2
                }
            }
            return path
        }
    }

    /// The ground kept, which is more than a ticket shows so that wider pictures can use it too.
    static let bounds = CGRect(x: -90, y: -30, width: 502, height: 490)
    /// Where the stops are fitted.
    private static let inner = CGRect(x: 46, y: 62, width: 230, height: 318)

    var water = Lines(), park = Lines(), building = Lines(), major = Lines(), street = Lines(), path = Lines()
    var stops: [CGPoint] = []
    /// The walk from each stop to the next, along the streets where they connect.
    var legs: [[CGPoint]] = []
    /// How much ground a point covers.
    var metersPerPoint = 1.0

    /// Where the stops and the walk between them lie.
    var extent: CGRect {
        let points = stops + legs.joined()
        guard let first = points.first else { return CGRect(x: 161, y: 215, width: 0, height: 0) }
        return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// The part to show in a picture of a given size, with the walk in the middle of the space inside the insets.
    func crop(for size: CGSize, insets: EdgeInsets = EdgeInsets()) -> CGRect {
        let room = CGSize(width: max(1, size.width - insets.leading - insets.trailing), height: max(1, size.height - insets.top - insets.bottom))
        let walk = extent.insetBy(dx: -40, dy: -46), all = PosterMap.bounds
        // Points of map to one point of picture: enough for the walk, never closer than a ticket's own view, never past the ground there is.
        var scale = max(walk.width / room.width, walk.height / room.height, 300 / size.width)
        scale = min(scale, all.width / size.width, all.height / size.height)
        let width = size.width * scale, height = size.height * scale
        let x = walk.midX - (insets.leading + room.width / 2) * scale, y = walk.midY - (insets.top + room.height / 2) * scale
        return CGRect(x: min(max(x, all.minX), all.maxX - width), y: min(max(y, all.minY), all.maxY - height), width: width, height: height)
    }

    // MARK: Placing it on the ground

    /// The walk between each pair of stops, as fractions of the whole world, for drawing on another map.
    func walk(through stops: [Stop]) -> [[CGPoint]] {
        guard let frame = Frame(stops) else { return [] }
        return legs.map { $0.map(frame.world) }
    }

    /// Turns places on the map, as fractions of the whole world, into a ticket's points.
    struct Frame: Sendable {
        let origin: CGPoint
        /// Points for the whole world's width.
        let scale: Double
        let metersPerPoint: Double

        static func world(_ lat: Double, _ lng: Double) -> CGPoint {
            let r = min(max(lat, -85), 85) * .pi / 180
            return CGPoint(x: (lng + 180) / 360, y: (1 - asinh(tan(r)) / .pi) / 2)
        }

        init?(_ stops: [Stop]) {
            let points = stops.map { Frame.world($0.lat, $0.lng) }
            guard let first = points.first else { return nil }
            let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            let metersAcross = 40_075_017 * cos(stops[0].lat * .pi / 180)
            // Never closer than half a kilometre across a ticket.
            let perPoint = max(box.width / inner.width, box.height / inner.height, 500 / 322 / metersAcross)
            scale = 1 / perPoint
            metersPerPoint = perPoint * metersAcross
            origin = CGPoint(x: box.midX - inner.midX * perPoint, y: box.midY - inner.midY * perPoint)
        }

        func point(_ world: CGPoint) -> CGPoint { CGPoint(x: (world.x - origin.x) * scale, y: (world.y - origin.y) * scale) }
        /// The other way: a ticket's point as a fraction of the whole world.
        func world(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x / scale + origin.x, y: point.y / scale + origin.y) }

        /// The latitude and longitude of a fraction of the whole world.
        static func place(_ world: CGPoint) -> (lat: Double, lng: Double) { (atan(sinh(.pi * (1 - 2 * world.y))) * 180 / .pi, world.x * 360 - 180) }

        /// The tiles under the ground kept, zoomed out until there are few enough.
        var tiles: [Basemap.Tile] {
            let all = PosterMap.bounds
            for z in stride(from: 14, through: 0, by: -1) {
                let n = pow(2, Double(z))
                func index(_ value: Double) -> Int { Int(min(max(value * n, 0), n - 1)) }
                let xs = index(origin.x + all.minX / scale)...index(origin.x + all.maxX / scale)
                let ys = index(origin.y + all.minY / scale)...index(origin.y + all.maxY / scale)
                if xs.count * ys.count <= 16 { return xs.flatMap { x in ys.map { Basemap.Tile(z: z, x: x, y: $0) } } }
            }
            return []
        }
    }

    /// Draws up a tour's map from tiles, each at the first of the places it's found in. Missing ones leave plain ground.
    init(stops: [Stop], frame: Frame, tile: (Basemap.Tile) -> Data?) {
        metersPerPoint = frame.metersPerPoint
        self.stops = stops.map { frame.point(Frame.world($0.lat, $0.lng)) }
        let keep = PosterMap.bounds.insetBy(dx: -12, dy: -12)
        let near = extent.insetBy(dx: -90, dy: -90)
        var walkable: [(points: [CGPoint], cost: Double)] = []

        for t in frame.tiles {
            guard let data = tile(t) else { continue }
            let n = pow(2, Double(t.z))
            VectorTile.read(data, layers: ["water", "landcover", "landuse", "building", "transportation"]) { layer, extent, feature in
                let kind = feature["class"] ?? ""
                let lines = feature.lines.map { line in
                    line.map { frame.point(CGPoint(x: (Double(t.x) + $0.x / extent) / n, y: (Double(t.y) + $0.y / extent) / n)) }
                }.filter { line in
                    guard let first = line.first else { return false }
                    return line.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -0.01, dy: -0.01).intersects(keep)
                }
                guard !lines.isEmpty else { return }
                switch layer {
                case "water" where feature.isArea && kind != "swimming_pool": lines.forEach { water.add(thin($0)) }
                case "landcover" where feature.isArea && ["grass", "wood"].contains(kind): lines.forEach { park.add(thin($0)) }
                case "landuse" where feature.isArea && ["pitch", "playground", "cemetery", "park", "garden"].contains(kind): lines.forEach { park.add(thin($0)) }
                case "building" where feature.isArea && metersPerPoint < 4: lines.forEach { building.add(thin($0)) }
                case "transportation" where !feature.isArea && feature["brunnel"] != "tunnel":
                    let subclass = feature["subclass"] ?? ""
                    guard !["corridor", "platform"].contains(subclass) else { return }
                    switch kind {
                    case "motorway", "trunk", "primary", "secondary": lines.forEach { major.add(thin($0)) }
                    case "tertiary", "minor", "busway": lines.forEach { street.add(thin($0)) }
                    case "path" where subclass == "pedestrian": lines.forEach { street.add(thin($0)) }
                    case "service", "path", "track": lines.forEach { path.add(thin($0)) }
                    default: return // railways, ferries and the like
                    }
                    if kind != "motorway" {
                        for line in lines where line.contains(where: near.contains) { walkable.append((line, kind == "service" ? 1.15 : kind == "trunk" ? 1.3 : 1)) }
                    }
                default: break
                }
            }
        }
        legs = StreetGraph.legs(through: self.stops, on: walkable, metersPerPoint: metersPerPoint)
    }

    /// Leaves out points too close together to see.
    private func thin(_ line: [CGPoint]) -> [CGPoint] {
        guard line.count > 2, var last = line.first else { return line }
        var kept = [last]
        for p in line.dropFirst().dropLast() where abs(p.x - last.x) + abs(p.y - last.y) > 0.5 { kept.append(p); last = p }
        kept.append(line[line.count - 1])
        return kept
    }
}

/// Streets joined where they meet, for finding the way on foot from one stop to the next.
nonisolated struct StreetGraph {
    private struct Segment { let a: CGPoint, b: CGPoint, cost: Double }
    private struct Cell: Hashable { let x: Int, y: Int }
    private var points: [CGPoint] = []
    private var edges: [[(to: Int, cost: Double)]] = []
    private var ids: [Cell: Int] = [:]
    private let grain: Double
    private let segments: [Segment]
    /// The corners along each segment, in order.
    private var chains: [[(along: Double, node: Int)]] = []
    /// Which streets each corner hangs together with, and the largest such lot.
    private var group: [Int] = []
    private var main = -1

    /// The walk between each pair of stops: along the streets, or straight there when they don't lead there sensibly.
    static func legs(through stops: [CGPoint], on lines: [(points: [CGPoint], cost: Double)], metersPerPoint: Double) -> [[CGPoint]] {
        guard stops.count > 1 else { return [] }
        let segments = lines.flatMap { line in
            zip(line.points, line.points.dropFirst()).compactMap { $0 == $1 ? nil : Segment(a: $0, b: $1, cost: line.cost) }
        }
        var graph = StreetGraph(segments, within: max(0.05, 2 / metersPerPoint))
        let doors = stops.map { graph.door(near: $0, within: 150 / metersPerPoint) }
        return stops.indices.dropLast().map { i in
            let from = stops[i], to = stops[i + 1]
            guard let start = doors[i], let end = doors[i + 1], hypot(from.x - to.x, from.y - to.y) > 0.5 else { return [from, to] }
            let a = graph.points[start], b = graph.points[end]
            // Between two rooms of a building there's no going out to the street.
            guard hypot(a.x - from.x, a.y - from.y) + hypot(b.x - to.x, b.y - to.y) < 2 * hypot(from.x - to.x, from.y - to.y) else { return [from, to] }
            guard let way = graph.way(from: start, to: end, limit: 3 * hypot(a.x - b.x, a.y - b.y) + 250 / metersPerPoint) else { return [from, to] }
            return simplified([from] + way + [to], within: 0.6)
        }
    }

    private static func closest(on s: Segment, to p: CGPoint) -> (point: CGPoint, along: Double, distance: Double) {
        let dx = s.b.x - s.a.x, dy = s.b.y - s.a.y
        let t = min(max(((p.x - s.a.x) * dx + (p.y - s.a.y) * dy) / (dx * dx + dy * dy), 0), 1)
        let q = CGPoint(x: s.a.x + dx * t, y: s.a.y + dy * t)
        return (q, t, hypot(q.x - p.x, q.y - p.y))
    }

    /// The way in from a stop: the nearest point of the streets that hang together, rather than of some courtyard's path.
    private mutating func door(near p: CGPoint, within reach: Double) -> Int? {
        var best: (segment: Int, point: CGPoint, along: Double)?, distance = reach
        for (i, s) in segments.enumerated() where chains[i].first.map({ group[$0.node] == main }) == true {
            guard min(s.a.x, s.b.x) - distance < p.x, max(s.a.x, s.b.x) + distance > p.x, min(s.a.y, s.b.y) - distance < p.y, max(s.a.y, s.b.y) + distance > p.y else { continue }
            let c = StreetGraph.closest(on: s, to: p)
            if c.distance < distance { (best, distance) = ((i, c.point, c.along), c.distance) }
        }
        guard let best else { return nil }
        // Joined to the corners on either side of it.
        points.append(best.point)
        edges.append([])
        group.append(main)
        let door = points.count - 1, chain = chains[best.segment]
        let next = chain.firstIndex { $0.along >= best.along } ?? chain.count - 1
        for corner in Set([chain[max(0, next - 1)].node, chain[next].node]) { join(door, corner, segments[best.segment].cost) }
        chains[best.segment].insert((best.along, door), at: next)
        return door
    }

    private mutating func join(_ a: Int, _ b: Int, _ rate: Double) {
        let cost = hypot(points[a].x - points[b].x, points[a].y - points[b].y) * rate
        edges[a].append((b, cost))
        edges[b].append((a, cost))
    }

    private init(_ segments: [Segment], within reach: Double) {
        self.segments = segments
        grain = reach / 2
        // Which segments pass through each square of a grid, to find the ones near a point.
        let side = max(reach * 2, 4)
        func cell(_ p: CGPoint) -> Cell { Cell(x: Int((p.x / side).rounded(.down)), y: Int((p.y / side).rounded(.down))) }
        var grid: [Cell: [Int]] = [:]
        for (i, s) in segments.enumerated() {
            let steps = max(1, Int(hypot(s.b.x - s.a.x, s.b.y - s.a.y) / side * 2))
            var last: Cell?
            for k in 0...steps {
                let t = Double(k) / Double(steps), c = cell(CGPoint(x: s.a.x + (s.b.x - s.a.x) * t, y: s.a.y + (s.b.y - s.a.y) * t))
                if c != last { grid[c, default: []].append(i); last = c }
            }
        }
        // A street can meet another partway along one of its segments, and tiles cut streets at their edges.
        var splits: [Int: [(along: Double, node: Int)]] = [:]
        var done: Set<Int> = []
        for p in segments.flatMap({ [$0.a, $0.b] }) {
            let node = id(p), c = cell(p)
            guard done.insert(node).inserted else { continue }
            for x in c.x - 1...c.x + 1 {
                for y in c.y - 1...c.y + 1 {
                    for i in grid[Cell(x: x, y: y)] ?? [] {
                        let near = StreetGraph.closest(on: segments[i], to: p)
                        if near.distance <= reach { splits[i, default: []].append((near.along, node)) }
                    }
                }
            }
        }
        for (i, s) in segments.enumerated() {
            let chain = [(along: 0, node: id(s.a))] + (splits[i] ?? []).sorted { $0.along < $1.along } + [(along: 1, node: id(s.b))]
            for (a, b) in zip(chain, chain.dropFirst()) where a.node != b.node { join(a.node, b.node, s.cost) }
            chains.append(chain)
        }
        // Which corners can be reached from which, and the biggest lot of them.
        group = Array(repeating: -1, count: points.count)
        var most = 0
        for start in points.indices where group[start] < 0 {
            var queue = [start], size = 0
            group[start] = start
            while let node = queue.popLast() {
                size += 1
                for edge in edges[node] where group[edge.to] < 0 { group[edge.to] = start; queue.append(edge.to) }
            }
            if size > most { (main, most) = (start, size) }
        }
    }

    private mutating func id(_ p: CGPoint) -> Int {
        let key = Cell(x: Int((p.x / grain).rounded()), y: Int((p.y / grain).rounded()))
        if let known = ids[key] { return known }
        ids[key] = points.count
        points.append(p)
        edges.append([])
        return points.count - 1
    }

    /// The shortest way, or nil if there's none within the limit.
    private func way(from start: Int, to goal: Int, limit: Double) -> [CGPoint]? {
        let target = points[goal]
        var cost = [start: 0.0], before: [Int: Int] = [:], heap = Heap()
        heap.push(0, start)
        while let (_, node) = heap.pop() {
            if node == goal {
                var way = [goal]
                while let previous = before[way[way.count - 1]] { way.append(previous) }
                return way.reversed().map { points[$0] }
            }
            let here = cost[node]!
            for edge in edges[node] {
                let there = here + edge.cost, p = points[edge.to], total = there + hypot(p.x - target.x, p.y - target.y)
                guard total <= limit, there < cost[edge.to] ?? .infinity else { continue }
                cost[edge.to] = there
                before[edge.to] = node
                heap.push(total, edge.to)
            }
        }
        return nil
    }

    /// Smallest first.
    private struct Heap {
        private var items: [(Double, Int)] = []
        mutating func push(_ value: Double, _ node: Int) {
            items.append((value, node))
            var i = items.count - 1
            while i > 0, items[i].0 < items[(i - 1) / 2].0 { items.swapAt(i, (i - 1) / 2); i = (i - 1) / 2 }
        }
        mutating func pop() -> (Double, Int)? {
            guard let top = items.first else { return nil }
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                while true {
                    let l = i * 2 + 1, r = l + 1
                    var least = i
                    if l < items.count, items[l].0 < items[least].0 { least = l }
                    if r < items.count, items[r].0 < items[least].0 { least = r }
                    if least == i { break }
                    items.swapAt(i, least)
                    i = least
                }
            }
            return top
        }
    }

    /// Drops the points a line would look the same without.
    private static func simplified(_ line: [CGPoint], within reach: Double) -> [CGPoint] {
        guard line.count > 2, let a = line.first, let b = line.last else { return line }
        let chord = Segment(a: a, b: b, cost: 1)
        var worst = 0, distance = 0.0
        for i in 1..<line.count - 1 {
            let d = a == b ? hypot(line[i].x - a.x, line[i].y - a.y) : closest(on: chord, to: line[i]).distance
            if d > distance { (worst, distance) = (i, d) }
        }
        guard distance > reach else { return [a, b] }
        return simplified(Array(line[...worst]), within: reach).dropLast() + simplified(Array(line[worst...]), within: reach)
    }
}

/// Reads a Mapbox vector tile, as much of the format as OpenFreeMap's tiles use.
nonisolated enum VectorTile {
    struct Feature {
        let lines: [[CGPoint]]
        let isArea: Bool
        fileprivate let tags: [String: String]
        subscript(_ key: String) -> String? { tags[key] }
    }

    /// Calls back for each feature of the named layers, whose points run from 0 to the layer's extent.
    static func read(_ data: Data, layers wanted: Set<String>, _ found: (_ layer: String, _ extent: Double, _ feature: Feature) -> Void) {
        let bytes = [UInt8](data)
        var tile = Reader(bytes: bytes, at: 0, end: bytes.count)
        while let field = tile.next() {
            guard field == 3, let layer = tile.block() else { tile.skip(); continue }
            var name = "", extent = 4096.0, keys: [String] = [], values: [String] = [], features: [Reader] = []
            var r = layer
            while let field = r.next() {
                switch field {
                case 1: name = r.string()
                case 2: if let f = r.block() { features.append(f) }
                case 3: keys.append(r.string())
                case 4:
                    var text = ""
                    if var value = r.block() { while let field = value.next() { if field == 1 { text = value.string() } else { value.skip() } } }
                    values.append(text) // only words matter here
                case 5: extent = Double(r.number())
                default: r.skip()
                }
            }
            guard wanted.contains(name), extent > 0 else { continue }
            for f in features {
                var f = f, tags: [String: String] = [:], type = 0, lines: [[CGPoint]] = []
                while let field = f.next() {
                    switch field {
                    case 2:
                        guard var pairs = f.block() else { break }
                        while !pairs.isDone {
                            let k = Int(truncatingIfNeeded: pairs.number()), v = Int(truncatingIfNeeded: pairs.number())
                            if keys.indices.contains(k), values.indices.contains(v) { tags[keys[k]] = values[v] }
                        }
                    case 3: type = Int(truncatingIfNeeded: f.number())
                    case 4: if var g = f.block() { lines = geometry(&g) }
                    default: f.skip()
                    }
                }
                if type == 2 || type == 3 { found(name, extent, Feature(lines: lines, isArea: type == 3, tags: tags)) }
            }
        }
    }

    private static func geometry(_ g: inout Reader) -> [[CGPoint]] {
        var lines: [[CGPoint]] = [], line: [CGPoint] = [], x = 0, y = 0
        func signed(_ n: UInt64) -> Int { Int(truncatingIfNeeded: n >> 1) ^ -Int(truncatingIfNeeded: n & 1) }
        while !g.isDone {
            let command = g.number(), count = command >> 3
            switch command & 7 {
            case 1, 2:
                for _ in 0..<count {
                    guard !g.isDone else { break }
                    x &+= signed(g.number()); y &+= signed(g.number())
                    if command & 7 == 1 { if line.count > 1 { lines.append(line) }; line = [] }
                    line.append(CGPoint(x: x, y: y))
                }
            default: if let first = line.first { line.append(first) } // back to where it began
            }
        }
        if line.count > 1 { lines.append(line) }
        return lines
    }

    /// Protocol Buffers, stopping quietly at the end of whatever it's given.
    private struct Reader {
        let bytes: [UInt8]
        var at: Int
        let end: Int
        var wire = 0
        init(bytes: [UInt8], at: Int, end: Int) { (self.bytes, self.at, self.end) = (bytes, at, end) }
        var isDone: Bool { at >= end }

        mutating func number() -> UInt64 {
            var value: UInt64 = 0, shift: UInt64 = 0
            while at < end {
                let byte = bytes[at]
                at += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { break }
                shift += 7
                if shift > 63 { break }
            }
            return value
        }

        /// The next field's number.
        mutating func next() -> Int? {
            guard !isDone else { return nil }
            let tag = number()
            wire = Int(tag & 7)
            return Int(truncatingIfNeeded: tag >> 3)
        }

        mutating func block() -> Reader? {
            guard wire == 2 else { return nil }
            let length = Int(clamping: number()), start = at
            at = min(end, start + min(length, end - start))
            return Reader(bytes: bytes, at: start, end: at)
        }

        mutating func string() -> String { block().map { String(decoding: bytes[$0.at..<$0.end], as: UTF8.self) } ?? "" }

        mutating func skip() {
            switch wire {
            case 0: _ = number()
            case 1: at = min(end, at + 8)
            case 2: _ = block()
            case 5: at = min(end, at + 4)
            default: at = end
            }
        }
    }
}

/// Every tour's poster map, made when it's first shown and kept on the phone, so it's there without a connection.
final class Posters {
    static let shared = Posters()
    private var maps: [String: PosterMap] = [:]
    /// Drawn from every tile it needs, so there's nothing more to add.
    private var finished: Set<String> = []
    private var making: [String: Task<(PosterMap, Bool)?, Never>] = [:]
    private let maker = Maker()

    /// Changes when the stops move.
    private func key(_ tour: Tour) -> String {
        let places = tour.stops.map { "\($0.lat),\($0.lng)" }.joined(separator: ";")
        return "\(tour.id)-\(String(sha256(places).prefix(12)))"
    }

    func ready(_ tour: Tour) -> PosterMap? { maps[key(tour)] }

    /// The map, fetching its streets if it may. `folder` is the tour's own, which may already hold some of them.
    func map(for tour: Tour, in folder: URL, mayFetch: Bool) async -> PosterMap? {
        let key = key(tour)
        if finished.contains(key) || (maps[key] != nil && !mayFetch) { return maps[key] }
        if let task = making[key] { return await task.value?.0 }
        let stops = tour.stops
        let task = Task { await maker.make(key, stops: stops, folder: folder, mayFetch: mayFetch) }
        making[key] = task
        let made = await task.value
        making[key] = nil
        if let made {
            maps[key] = made.0
            if made.1 { finished.insert(key) }
        }
        return maps[key]
    }

    /// One at a time and off the main thread, since a big city takes a moment.
    private actor Maker {
        private let kept = URL.applicationSupportDirectory.appending(path: "Posters")
        private let tiles = URL.cachesDirectory.appending(path: "PosterTiles")

        func make(_ key: String, stops: [Stop], folder: URL, mayFetch: Bool) async -> (PosterMap, Bool)? {
            let file = kept.appending(path: "\(key).plist")
            if let data = try? Data(contentsOf: file), let map = try? PropertyListDecoder().decode(PosterMap.self, from: data) { return (map, true) }
            guard let frame = PosterMap.Frame(stops) else { return nil }
            for place in [kept, tiles] { try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
            let needed = frame.tiles
            func saved(_ tile: Basemap.Tile) -> URL? {
                [folder, tiles].map { $0.appending(path: tile.fileName) }.first { FileManager.default.fileExists(atPath: $0.path) }
            }
            if mayFetch { try? await Basemap.download(needed.filter { saved($0) == nil }, to: tiles) }
            let isWhole = needed.allSatisfy { saved($0) != nil }
            let map = PosterMap(stops: stops, frame: frame) { saved($0).flatMap { try? Data(contentsOf: $0) } }
            if isWhole {
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                try? encoder.encode(map).write(to: file, options: .atomic)
                var folder = kept, values = URLResourceValues()
                values.isExcludedFromBackup = true // it can be made again
                try? folder.setResourceValues(values)
            }
            return (map, isWhole)
        }
    }
}
