import CoreLocation
import Foundation

/// The streets around a tour, for when there's no connection. Apple's maps can't be saved, so these are
/// OpenStreetMap vector tiles from OpenFreeMap, saved with each tour and drawn by `OfflineMap`.
nonisolated struct Basemap: Sendable {
    static let attribution = "© OpenMapTiles © OpenStreetMap"
    /// Where the tiles are, and the zoom level they were saved at.
    let folder: URL
    let zoom: Int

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

    /// Saved tiles. Nil if any is missing, so a half-downloaded map is never shown.
    init?(tiles: [Tile], in folder: URL) {
        guard let first = tiles.first, tiles.allSatisfy({ FileManager.default.fileExists(atPath: folder.appending(path: $0.fileName).path) }) else { return nil }
        self.folder = folder
        zoom = first.z
    }
}
