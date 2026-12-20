import CoreLocation
import Foundation

/// The streets around a tour, for when there's no connection. Apple's maps can't be saved, so these are
/// OpenStreetMap vector tiles from OpenFreeMap, saved with each tour.
nonisolated struct Basemap: Sendable {
    enum Kind: Sendable, CaseIterable { case park, plaza, water, building, path, rail, service, minor, street, major }
    struct Shape: Sendable { let outline: [CLLocationCoordinate2D]; let holes: [[CLLocationCoordinate2D]] }
    struct Label: Sendable {
        enum Kind: Sendable { case road, water, park, area }
        let name: String
        let coordinate: CLLocationCoordinate2D
        let kind: Kind
        /// Which way the road runs where the label sits, in radians clockwise from east on the map. Zero for the rest.
        var angle = 0.0
        /// Higher for bigger roads, so their names win when labels collide.
        var rank = 0
    }

    static let attribution = "© OpenMapTiles © OpenStreetMap"
    var areas: [Kind: [Shape]] = [:]
    var lines: [Kind: [[CLLocationCoordinate2D]]] = [:]
    var labels: [Label] = []

    struct Tile: Hashable, Sendable {
        let z: Int, x: Int, y: Int
        var fileName: String { "map-\(z)-\(x)-\(y).pbf" }
    }

    /// The tiles covering the stops plus about 400 m, zoomed out until there are few enough.
    static func tiles(for stops: [Stop]) -> [Tile] {
        guard let first = stops.first else { return [] }
        let pad = 0.0035, lngPad = pad / max(0.2, cos(first.lat * .pi / 180))
        let lats = stops.map(\.lat), lngs = stops.map(\.lng)
        func column(_ lng: Double, _ n: Double) -> Int { Int(min(max((lng + 180) / 360 * n, 0), n - 1)) }
        func row(_ lat: Double, _ n: Double) -> Int {
            let r = min(max(lat, -85), 85) * .pi / 180
            return Int(min(max((1 - asinh(tan(r)) / .pi) / 2 * n, 0), n - 1))
        }
        for z in stride(from: 14, through: 0, by: -1) {
            let n = pow(2, Double(z))
            let xs = column(lngs.min()! - lngPad, n)...column(lngs.max()! + lngPad, n)
            let ys = row(lats.max()! + pad, n)...row(lats.min()! - pad, n)
            if xs.count * ys.count <= 16 { return xs.flatMap { x in ys.map { Tile(z: z, x: x, y: $0) } } }
        }
        return []
    }

    /// Saves any tiles that aren't already in the folder.
    static func download(_ tiles: [Tile], to folder: URL) async throws {
        let missing = tiles.filter { !FileManager.default.fileExists(atPath: folder.appending(path: $0.fileName).path) }
        guard !missing.isEmpty else { return }
        struct Source: Decodable { let tiles: [String] }
        let source = try JSONDecoder().decode(Source.self, from: await fetch(URL(string: "https://tiles.openfreemap.org/planet")!))
        guard let template = source.tiles.first else { throw URLError(.badServerResponse) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (i, tile) in missing.enumerated() {
                if i >= 4 { try await group.next() } // at most four at once, as OpenFreeMap asks
                let address = template.replacing("{z}", with: "\(tile.z)").replacing("{x}", with: "\(tile.x)").replacing("{y}", with: "\(tile.y)")
                guard let url = URL(string: address) else { throw URLError(.badURL) }
                group.addTask { try await fetch(url).write(to: folder.appending(path: tile.fileName), options: .atomic) }
            }
            try await group.waitForAll()
        }
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("TourGuideApp-iOS/1.0 (offline tour download)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// Reads saved tiles. Nil if any is missing, so a half-downloaded map is never shown.
    init?(tiles: [Tile], in folder: URL) {
        guard !tiles.isEmpty else { return nil }
        var names: [String: (length: Int, label: Label)] = [:]
        for tile in tiles {
            guard let data = try? Data(contentsOf: folder.appending(path: tile.fileName)), let layers = try? VectorTile.layers(in: data) else { return nil }
            for layer in layers { add(layer, tile, &names) }
        }
        labels = names.values.map(\.label)
    }

    private mutating func add(_ layer: VectorTile.Layer, _ tile: Tile, _ names: inout [String: (length: Int, label: Label)]) {
        let n = pow(2, Double(tile.z)), extent = Double(layer.extent)
        func place(_ p: VectorTile.Point) -> CLLocationCoordinate2D {
            let x = (Double(tile.x) + Double(p.x) / extent) / n, y = (Double(tile.y) + Double(p.y) / extent) / n
            return .init(latitude: atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi, longitude: x * 360 - 180)
        }
        for feature in layer.features {
            let type = feature.tags["class"] ?? "", sub = feature.tags["subclass"] ?? ""
            let name = feature.tags["name:latin"] ?? feature.tags["name"]
            var area: Kind?, line: Kind?
            switch layer.name {
            case "building": area = .building
            case "water": area = .water
            case "landcover" where ["grass", "wood"].contains(type): area = .park
            case "landuse" where ["pitch", "playground", "cemetery", "park", "garden"].contains(type): area = .park
            case "transportation" where feature.tags["brunnel"] != "tunnel":
                if feature.isPolygon {
                    if ["pedestrian", "footway"].contains(sub) || ["bridge", "pier"].contains(type) { area = .plaza }
                } else {
                    line = switch type {
                    case "motorway", "trunk", "primary": .major
                    case "secondary", "tertiary": .street
                    case "minor", "busway": .minor
                    case "service", "track": .service
                    case "path" where !["corridor", "platform"].contains(sub): .path
                    case "rail": .rail
                    default: nil
                    }
                }
            default: break
            }
            if let area, feature.isPolygon {
                for polygon in feature.polygons where polygon[0].count > 2 {
                    areas[area, default: []].append(Shape(outline: polygon[0].map(place), holes: polygon.dropFirst().map { $0.map(place) }))
                }
            }
            if let line { lines[line, default: []] += feature.parts.filter { $0.count > 1 }.map { $0.map(place) } }

            // One label per name, on its longest piece.
            let kind: Label.Kind? = switch layer.name {
            case "transportation_name" where !["corridor", "platform"].contains(sub): .road
            case "water_name": .water
            case "park": .park
            case "place" where ["neighbourhood", "quarter", "suburb"].contains(type): .area
            default: nil
            }
            guard let kind, let name, let longest = feature.parts.max(by: { $0.count < $1.count }), !longest.isEmpty,
                  longest.count > names[name]?.length ?? 0 else { continue }
            let middle = longest.count / 2
            // Tiles also carry names from just beyond their edges, where there's no map to put them on.
            guard (0...layer.extent).contains(longest[middle].x), (0...layer.extent).contains(longest[middle].y) else { continue }
            var label = Label(name: name, coordinate: place(longest[middle]), kind: kind)
            if kind == .road, longest.count > 1 {
                // The direction of the piece the label sits on, kept upright.
                let a = longest[max(0, middle - 1)], b = longest[min(longest.count - 1, max(1, middle))]
                var angle = atan2(Double(b.y - a.y), Double(b.x - a.x))
                if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
                label.angle = angle
                label.rank = switch type { case "motorway", "trunk", "primary": 3; case "secondary", "tertiary": 2; case "minor": 1; default: 0 }
            }
            names[name] = (longest.count, label)
        }
    }
}

/// A small reader for Mapbox Vector Tiles, covering only what the offline map draws.
nonisolated enum VectorTile {
    struct Malformed: Error {}
    struct Point: Equatable { var x: Int, y: Int }
    struct Feature {
        var tags: [String: String] = [:]
        var isPolygon = false
        var parts: [[Point]] = []

        /// Groups rings into outlines, each followed by its holes. Outlines have a positive area in tile coordinates.
        var polygons: [[[Point]]] {
            var out: [[[Point]]] = []
            for ring in parts {
                var area = 0
                for (a, b) in zip(ring, ring.dropFirst() + ring.prefix(1)) { area += a.x * b.y - b.x * a.y }
                if area > 0 { out.append([ring]) } else if area < 0, !out.isEmpty { out[out.count - 1].append(ring) }
            }
            return out
        }
    }
    struct Layer { var name = ""; var extent = 4096; var features: [Feature] = [] }

    static func layers(in data: Data) throws -> [Layer] {
        var reader = Reader(bytes: [UInt8](data)[...])
        var layers: [Layer] = []
        while let (field, value) = try reader.next() { if field == 3 { layers.append(try layer(value.bytes())) } }
        return layers
    }

    private static func layer(_ bytes: ArraySlice<UInt8>) throws -> Layer {
        var reader = Reader(bytes: bytes)
        var layer = Layer(), keys: [String] = [], values: [String?] = [], raw: [ArraySlice<UInt8>] = []
        while let (field, value) = try reader.next() {
            switch field {
            case 1: layer.name = String(decoding: try value.bytes(), as: UTF8.self)
            case 2: raw.append(try value.bytes())
            case 3: keys.append(String(decoding: try value.bytes(), as: UTF8.self))
            case 4:
                var inner = Reader(bytes: try value.bytes()), text: String?
                while let (f, v) = try inner.next() { if f == 1 { text = String(decoding: try v.bytes(), as: UTF8.self) } }
                values.append(text) // numbers and booleans aren't needed
            case 5: layer.extent = max(1, try value.int())
            default: break
            }
        }
        layer.features = try raw.map { try feature($0, keys, values) }
        return layer
    }

    private static func feature(_ bytes: ArraySlice<UInt8>, _ keys: [String], _ values: [String?]) throws -> Feature {
        var reader = Reader(bytes: bytes), feature = Feature()
        while let (field, value) = try reader.next() {
            switch field {
            case 2:
                let tags = try integers(value.bytes())
                for i in stride(from: 0, to: tags.count - 1, by: 2) where keys.indices.contains(tags[i]) && values.indices.contains(tags[i + 1]) {
                    feature.tags[keys[tags[i]]] = values[tags[i + 1]]
                }
            case 3: feature.isPolygon = try value.int() == 3
            case 4: feature.parts = try geometry(integers(value.bytes()))
            default: break
            }
        }
        return feature
    }

    private static func integers(_ bytes: ArraySlice<UInt8>) throws -> [Int] {
        var reader = Reader(bytes: bytes), out: [Int] = []
        while !reader.bytes.isEmpty { out.append(try reader.varint()) }
        return out
    }

    private static func geometry(_ commands: [Int]) throws -> [[Point]] {
        var parts: [[Point]] = [], at = Point(x: 0, y: 0), i = 0
        while i < commands.count {
            let command = commands[i] & 7, count = commands[i] >> 3
            i += 1
            if command == 7 { continue } // close path
            guard command == 1 || command == 2, count <= (commands.count - i) / 2 else { throw Malformed() }
            for _ in 0..<count {
                at.x &+= (commands[i] >> 1) ^ -(commands[i] & 1)
                at.y &+= (commands[i + 1] >> 1) ^ -(commands[i + 1] & 1)
                i += 2
                if command == 1 { parts.append([at]) } else if parts.isEmpty { throw Malformed() } else { parts[parts.count - 1].append(at) }
            }
        }
        return parts
    }

    private enum Value {
        case number(Int), data(ArraySlice<UInt8>)
        func int() throws -> Int { if case .number(let n) = self { n } else { throw Malformed() } }
        func bytes() throws -> ArraySlice<UInt8> { if case .data(let d) = self { d } else { throw Malformed() } }
    }

    /// Walks protobuf fields.
    private struct Reader {
        var bytes: ArraySlice<UInt8>

        mutating func varint() throws -> Int {
            var result: UInt64 = 0, shift: UInt64 = 0
            while let byte = bytes.popFirst() {
                guard shift < 64 else { throw Malformed() }
                result |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return Int(truncatingIfNeeded: result) }
                shift += 7
            }
            throw Malformed()
        }

        mutating func next() throws -> (Int, Value)? {
            if bytes.isEmpty { return nil }
            let tag = try varint()
            func take(_ n: Int, _ bytes: inout ArraySlice<UInt8>) throws -> ArraySlice<UInt8> {
                guard n >= 0, n <= bytes.count else { throw Malformed() }
                defer { bytes = bytes.dropFirst(n) }
                return bytes.prefix(n)
            }
            switch tag & 7 {
            case 0: return (tag >> 3, .number(try varint()))
            case 1: return (tag >> 3, .data(try take(8, &bytes)))
            case 2: return (tag >> 3, .data(try take(try varint(), &bytes)))
            case 5: return (tag >> 3, .data(try take(4, &bytes)))
            default: throw Malformed()
            }
        }
    }
}
