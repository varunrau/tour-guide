import MapKit
import SwiftUI

/// Tours near enough to each other to be one trip: a city and its day trips.
struct Place: Identifiable, Hashable {
    let tours: [Tour]
    /// The tour with the most stops, which names and pictures the place.
    var main: Tour { tours.max { $0.stops.count < $1.stops.count }! }
    var id: String { main.id }

    /// Roughly where it is.
    var center: CLLocation {
        CLLocation(latitude: main.stops.map(\.lat).reduce(0, +) / Double(main.stops.count), longitude: main.stops.map(\.lng).reduce(0, +) / Double(main.stops.count))
    }

    /// The stop the others are closest to, which is in the town and not between two.
    var middle: CLLocation {
        let points = tours.flatMap(\.stops).map { CLLocation(latitude: $0.lat, longitude: $0.lng) }
        let sample = points.count > 120 ? stride(from: 0, to: points.count, by: points.count / 120).map { points[$0] } : points
        return sample.min { a, b in sample.reduce(0) { $0 + $1.distance(from: a) } < sample.reduce(0) { $0 + $1.distance(from: b) } } ?? points[0]
    }

    /// Joins tours whose middles are within 40 km of a tour already in the group, biggest places first.
    static func gather(_ tours: [Tour]) -> [Place] {
        var groups: [[(tour: Tour, at: CLLocation)]] = []
        for tour in tours where !tour.stops.isEmpty {
            let at = CLLocation(latitude: tour.stops.map(\.lat).reduce(0, +) / Double(tour.stops.count),
                                longitude: tour.stops.map(\.lng).reduce(0, +) / Double(tour.stops.count))
            let near = groups.indices.filter { groups[$0].contains { $0.at.distance(from: at) < 40_000 } }
            let merged = near.flatMap { groups[$0] } + [(tour, at)]
            for i in near.reversed() { groups.remove(at: i) }
            groups.append(merged)
        }
        return groups.map { Place(tours: $0.map(\.tour)) }.sorted { ($0.tours.count, $1.id) > ($1.tours.count, $0.id) }
    }

    static func == (a: Place, b: Place) -> Bool { a.tours.map(\.id) == b.tours.map(\.id) }
    func hash(into hasher: inout Hasher) { hasher.combine(tours.map(\.id)) }
}

/// What places are called, asked of Apple Maps once and remembered.
@Observable
final class PlaceNames {
    private var names = UserDefaults.standard.dictionary(forKey: "placeNames") as? [String: String] ?? [:]

    subscript(_ place: Place) -> String {
        names[place.id] ?? place.main.place.components(separatedBy: ",").first ?? place.main.title
    }

    func find(_ places: [Place]) async {
        for place in places where names[place.id] == nil {
            guard let request = MKReverseGeocodingRequest(location: place.middle),
                  let city = try? await request.mapItems.first?.addressRepresentations?.cityName else { continue }
            names[place.id] = city
            UserDefaults.standard.set(names, forKey: "placeNames")
        }
    }
}

/// A place near you that none of your tours visits.
struct Idea: Identifiable, Hashable {
    let name: String
    let city: String?
    var id: String { name }

    var prompt: String {
        if let city { String(localized: "Make me an audio tour of \(name) in \(city) with Tour Guide.") }
        else { String(localized: "Make me an audio tour of \(name) with Tour Guide.") }
    }

    /// Museums, landmarks and parks within 2 km, leaving out any within 300 m of a stop you have.
    static func near(_ here: CLLocation, avoiding tours: [Tour]) async -> [Idea] {
        let request = MKLocalPointsOfInterestRequest(center: here.coordinate, radius: 2000)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.museum, .landmark, .castle, .fortress, .nationalMonument, .park, .aquarium, .zoo])
        guard let items = try? await MKLocalSearch(request: request).start().mapItems else { return [] }
        let stops = tours.flatMap(\.stops).map { CLLocation(latitude: $0.lat, longitude: $0.lng) }
        var seen: Set<String> = []
        return items
            .filter { item in !stops.contains { $0.distance(from: item.location) < 300 } }
            .sorted { $0.location.distance(from: here) < $1.location.distance(from: here) }
            .compactMap { item in
                guard let name = item.name, seen.insert(name).inserted else { return nil }
                return Idea(name: name, city: item.addressRepresentations?.cityName)
            }
            .prefix(5).map { $0 }
    }
}

/// Lays its children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = size(of: subviews[i], width: bounds.width)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    /// Its own size, unless that's wider than a whole row.
    private func size(of view: LayoutSubview, width: CGFloat) -> CGSize {
        let size = view.sizeThatFits(.unspecified)
        return size.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : size
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = size(of: subviews[i], width: width)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row(y: rows[rows.count - 1].y + rows[rows.count - 1].height + spacing))
            }
            rows[rows.count - 1].width += (rows[rows.count - 1].items.isEmpty ? 0 : spacing) + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            rows[rows.count - 1].items.append(i)
        }
        return rows
    }
}

/// Where the phone is, found once, for what's nearby.
@Observable
final class Whereabouts: NSObject, CLLocationManagerDelegate {
    private(set) var location: CLLocation?
    private let manager = CLLocationManager()

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.requestLocation() }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) { manager.requestLocation() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in location = last }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}
