import MapKit
import SwiftUI

/// The top of the library: where you left off, what's nearby, your places, the tours inside the ones
/// you've started, and places near you that have no tour yet.
struct Today: View {
    @Environment(Store.self) private var store
    @State private var whereabouts = Whereabouts()
    @State private var names: [String: String] = UserDefaults.standard.dictionary(forKey: "placeNames") as? [String: String] ?? [:]
    @State private var ideas: [Idea] = []
    @State private var copied: Idea?
    @Binding var place: Place?

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            if let resume { ResumeCard(resume: resume) }
            if !nearby.isEmpty { nearYou }
            if places.count > 1 { yourPlaces }
            if !deeper.isEmpty { goDeeper }
            if !ideas.isEmpty { nextTour }
        }
        .onAppear { whereabouts.start() }
        .task(id: places.map(\.id)) { await name(places) }
        .task(id: whereabouts.location.map { "\(($0.coordinate.latitude * 100).rounded()),\(($0.coordinate.longitude * 100).rounded())" }) {
            if let location = whereabouts.location { ideas = await Idea.near(location, avoiding: allTours) }
        }
    }

    // MARK: What's in the library

    /// Every tour on the phone, translated as chosen, those inside others included.
    private var allTours: [Tour] {
        store.tours.values.map { $0.translated(to: store.language(for: $0)) }.sorted { $0.id < $1.id }
    }

    struct Resume { let tour: Tour; let index: Int }

    /// The tour listened to last, unless it was left on its final stop.
    private var resume: Resume? {
        for (id, left) in store.leftOff.sorted(by: { $0.value.at > $1.value.at }) {
            guard let tour = store.tours[id].map({ $0.translated(to: store.language(for: $0)) }),
                  let index = tour.stops.firstIndex(where: { $0.id == left.stop }) else { continue }
            return index == tour.stops.count - 1 ? nil : Resume(tour: tour, index: index)
        }
        return nil
    }

    /// Tours with a stop within walking distance, nearest first.
    private var nearby: [(tour: Tour, meters: Double)] {
        guard let here = whereabouts.location else { return [] }
        return allTours.compactMap { tour in
            let meters = tour.stops.map { CLLocation(latitude: $0.lat, longitude: $0.lng).distance(from: here) }.min() ?? .infinity
            return meters < 5000 ? (tour, meters) : nil
        }
        .sorted { $0.meters < $1.meters }
        .prefix(10).map { $0 }
    }

    private var places: [Place] { Place.gather(allTours) }

    /// Tours that open from the stops of tours you've started, and that you haven't started yourself.
    private var deeper: [(detail: DetailTour, from: Tour, stop: Int)] {
        var found: [(DetailTour, Tour, Int)] = [], seen: Set<String> = []
        for (id, _) in store.leftOff.sorted(by: { $0.value.at > $1.value.at }) {
            guard let tour = store.tours[id].map({ $0.translated(to: store.language(for: $0)) }) else { continue }
            for (i, stop) in tour.stops.enumerated() {
                guard let detail = stop.detailTour, store.leftOff[detail.id] == nil, seen.insert(detail.id).inserted else { continue }
                found.append((detail, tour, i + 1))
            }
        }
        return Array(found.prefix(5))
    }

    // MARK: Sections

    private func header(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.heading(.title2))
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 20)
    }

    private var nearYou: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Near you")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(nearby, id: \.tour.id) { near in
                        NavigationLink(value: near.tour.id) {
                            VStack(alignment: .leading, spacing: 6) {
                                MediaImage(url: store.coverURL(for: near.tour.listing), maxPixels: 600)
                                    .frame(width: 150, height: 190)
                                    .clipShape(.rect(cornerRadius: 20))
                                Text(near.tour.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                Text("\(distance(near.meters)) · \(near.tour.stops.count) stops").font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(width: 150, alignment: .leading)
                            .multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }

    private var yourPlaces: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Your places")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(places) { place in
                    Button { self.place = place } label: {
                        MediaImage(url: store.coverURL(for: place.main.listing), maxPixels: 700)
                            .frame(height: 120)
                            .overlay { Color.black.opacity(0.35) }
                            .overlay(alignment: .bottomLeading) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name(of: place)).font(.heading(.title3)).lineLimit(1)
                                    Text("\(place.tours.count) tours").font(.footnote).opacity(0.9)
                                }
                                .foregroundStyle(.white)
                                .padding(14)
                            }
                            .clipShape(.rect(cornerRadius: 20))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var goDeeper: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Go deeper", "Tours that open from the stops of tours you’ve started")
            VStack(spacing: 0) {
                ForEach(Array(deeper.enumerated()), id: \.element.detail.id) { i, item in
                    if i > 0 { Divider().padding(.leading, 82) }
                    NavigationLink(value: item.detail.id) {
                        HStack(spacing: 12) {
                            MediaImage(url: store.coverURL(for: item.detail), maxPixels: 200)
                                .frame(width: 56, height: 56)
                                .clipShape(.rect(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.detail.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                Text("From \(item.from.title), stop \(item.stop)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
            .padding(.horizontal, 20)
        }
    }

    private var nextTour: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Your next tour", systemImage: "sparkles").font(.heading(.title3))
            Text("Places near you without a tour yet. Tap one to copy a request for your AI agent.")
                .font(.subheadline).foregroundStyle(.secondary)
            FlowLayout(spacing: 8) {
                ForEach(ideas) { idea in
                    Button {
                        UIPasteboard.general.string = idea.prompt
                        withAnimation { copied = idea }
                    } label: {
                        Label(idea.name, systemImage: copied == idea ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(Color(.systemBackground), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Copies a request for your AI agent")
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 24))
        .padding(.horizontal, 20)
        .sensoryFeedback(.success, trigger: copied)
    }

    // MARK: Helpers

    private func distance(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    private func name(of place: Place) -> String {
        names[place.id] ?? place.main.place.components(separatedBy: ",").first ?? place.main.title
    }

    /// Asks Apple Maps for the town each place is in, once, and remembers the answer.
    private func name(_ places: [Place]) async {
        for place in places where names[place.id] == nil {
            guard let request = MKReverseGeocodingRequest(location: place.middle),
                  let city = try? await request.mapItems.first?.addressRepresentations?.cityName else { continue }
            names[place.id] = city
            UserDefaults.standard.set(names, forKey: "placeNames")
        }
    }
}

/// Tours near enough to each other to be one trip: a city and its day trips.
struct Place: Identifiable, Hashable {
    let tours: [Tour]
    /// The tour with the most stops, which names and pictures the place.
    var main: Tour { tours.max { $0.stops.count < $1.stops.count }! }
    var id: String { main.id }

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

/// A place's tours, the ones the others open from first.
struct PlaceView: View {
    @Environment(Store.self) private var store
    let place: Place
    let name: String

    private var ordered: [Tour] {
        let inside = Set(place.tours.flatMap(\.detailIDs))
        return place.tours.filter { !inside.contains($0.id) }.sorted { $0.stops.count > $1.stops.count }
            + place.tours.filter { inside.contains($0.id) }.sorted { $0.title < $1.title }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 16) {
                ForEach(ordered) { tour in
                    NavigationLink(value: tour.id) {
                        VStack(alignment: .leading, spacing: 6) {
                            MediaImage(url: store.coverURL(for: tour.listing), maxPixels: 700, shape: .ratio(4 / 3))
                                .clipShape(.rect(cornerRadius: 18))
                            Text(tour.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text("\(tour.stops.count) stops").font(.footnote).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
        .navigationTitle(name)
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

/// The big card at the top: the stop you were on, to carry on from.
private struct ResumeCard: View {
    @Environment(Store.self) private var store
    let resume: Today.Resume

    private var stop: Stop { resume.tour.stops[resume.index] }
    private var picture: URL? { stop.images.first.map { store.url(for: $0, in: resume.tour.id) } ?? store.coverURL(for: resume.tour.listing) }

    var body: some View {
        Button {
            store.openingStop = (resume.tour.id, stop.id)
            store.path = [resume.tour.id]
        } label: {
            MediaImage(url: picture, maxPixels: 1200)
                .frame(height: 300)
                .overlay { PhotoScrim() }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pick up where you left off").font(.caption.weight(.bold)).textCase(.uppercase).opacity(0.9)
                        Text(resume.tour.title).font(.heading(.title2)).lineLimit(2)
                        Text("Stop \(resume.index + 1) of \(resume.tour.stops.count) · \(stop.title)").font(.subheadline).opacity(0.88).lineLimit(1)
                        HStack(spacing: 12) {
                            ProgressView(value: Double(resume.index + 1), total: Double(resume.tour.stops.count)).tint(.white)
                            Image(systemName: "play.fill").font(.body)
                                .foregroundStyle(.black)
                                .frame(width: 44, height: 44)
                                .background(.white, in: .circle)
                        }
                        .padding(.top, 4)
                    }
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.white)
                    .padding(20)
                }
                .clipShape(.rect(cornerRadius: 28))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .accessibilityLabel("Pick up where you left off: \(resume.tour.title), stop \(resume.index + 1) of \(resume.tour.stops.count)")
    }
}

/// Lays its children out in rows, wrapping when a row is full.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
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
