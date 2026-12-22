import MapKit
import SwiftUI

/// Every stop of every tour in the library on one map, each in its tour's colour.
struct LibraryMap: View {
    @Environment(Store.self) private var store
    @State private var selection: Place?
    @State private var playing: Place?
    @State private var location = LocationPermission()
    @State private var position: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var width: CGFloat = 390
    @Namespace private var pictures

    /// A stop and the tour it belongs to.
    struct Place: Hashable, Identifiable {
        let tourID: String
        let stopID: String
        var id: String { tourID + "/" + stopID }
    }

    /// The library's tours on this phone, with those inside them, each once.
    private var tours: [Tour] {
        var seen: Set<String> = []
        var queue = store.library.map(\.id).reversed() as [String]
        var found: [Tour] = []
        while let id = queue.popLast() {
            guard seen.insert(id).inserted, let tour = store.tours[id] else { continue }
            let shown = tour.translated(to: store.language(for: tour))
            found.append(shown)
            queue.append(contentsOf: shown.detailIDs.reversed())
        }
        return found
    }

    private struct Pin: Identifiable {
        let place: Place
        let title: String
        let number: Int
        let coordinate: CLLocationCoordinate2D
        let accent: Color
        var id: String { place.id }
    }

    private func pins(_ tours: [Tour]) -> [Pin] {
        tours.flatMap { tour in
            tour.stops.enumerated().map { i, stop in
                Pin(place: Place(tourID: tour.id, stopID: stop.id), title: stop.title, number: i + 1,
                    coordinate: CLLocationCoordinate2D(latitude: stop.lat, longitude: stop.lng), accent: Color(tour.accent))
            }
        }
    }

    /// Stops close enough on screen to overlap, gathered into one marker.
    private struct Cluster: Identifiable {
        var pins: [Pin]
        var x: Double, y: Double // where its first stop sits, in map units
        var id: String { pins[0].id }
        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: pins.map(\.coordinate.latitude).reduce(0, +) / Double(pins.count),
                                   longitude: pins.map(\.coordinate.longitude).reduce(0, +) / Double(pins.count))
        }
    }

    /// Gathers stops that would sit within a marker's width of each other at the map's current zoom.
    /// The selected stop always stands alone, so its card has a pin to point at.
    private func clusters(_ pins: [Pin]) -> [Cluster] {
        guard let region else { return pins.map { Cluster(pins: [$0], x: 0, y: 0) } }
        let reach = MKMapSize.world.width * region.span.longitudeDelta / 360 / max(width, 1) * 40
        var found: [Cluster] = []
        for pin in pins {
            let point = MKMapPoint(pin.coordinate)
            if pin.place != selection,
               let i = found.firstIndex(where: { $0.pins[0].place != selection && abs($0.x - point.x) < reach && abs($0.y - point.y) < reach }) {
                found[i].pins.append(pin)
            } else {
                found.append(Cluster(pins: [pin], x: point.x, y: point.y))
            }
        }
        return found
    }

    var body: some View {
        let tours = tours
        Map(position: $position, selection: $selection) {
            if location.granted { UserAnnotation() }
            ForEach(clusters(pins(tours))) { cluster in
                if cluster.pins.count == 1, let pin = cluster.pins.first {
                    MapKit.Annotation(pin.title, coordinate: pin.coordinate) {
                        StopBadge(number: pin.number, size: 30)
                            .tint(pin.accent)
                            .overlay { Circle().stroke(.white, lineWidth: 2) }
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                            .scaleEffect(selection == pin.place ? 1.3 : 1)
                            .animation(.snappy, value: selection == pin.place)
                    }
                    .annotationTitles(.hidden)
                    .tag(pin.place)
                } else {
                    MapKit.Annotation("\(cluster.pins.count) stops", coordinate: cluster.coordinate) {
                        clusterMarker(cluster)
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .onMapCameraChange { region = $0.region }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton(); MapCompass(); MapPitchToggle() }
        .onAppear { location.request() }
        .safeAreaInset(edge: .bottom) {
            if let selection, let tour = tours.first(where: { $0.id == selection.tourID }),
               let i = tour.stops.firstIndex(where: { $0.id == selection.stopID }) {
                card(tour: tour, stop: tour.stops[i], number: i + 1)
                    .opens("library-card", in: pictures, corner: 26)
                    .padding(.horizontal, 12)
                    .id(selection)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: selection)
        .fullScreenCover(item: $playing) { place in
            if let tour = tours.first(where: { $0.id == place.tourID }) {
                StopPager(tour: tour, startingAt: place.stopID) { selection = Place(tourID: place.tourID, stopID: $0) }
                    .navigationTransition(.zoom(sourceID: "library-card", in: pictures))
            }
        }
    }

    /// A disc showing how many stops are gathered; tapping it zooms in until they come apart.
    private func clusterMarker(_ cluster: Cluster) -> some View {
        let accents = Set(cluster.pins.map(\.place.tourID))
        return Text(cluster.pins.count, format: .number)
            .font(.subheadline.bold()).monospacedDigit()
            .foregroundStyle(.white)
            .frame(minWidth: 36, minHeight: 36)
            .padding(.horizontal, cluster.pins.count > 99 ? 4 : 0)
            .background(accents.count == 1 ? cluster.pins[0].accent : Color.gray, in: .capsule)
            .overlay { Capsule().stroke(.white, lineWidth: 2) }
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .onTapGesture { zoom(into: cluster) }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Zooms in on these stops")
    }

    private func zoom(into cluster: Cluster) {
        let rect = cluster.pins.map { MKMapRect(origin: MKMapPoint($0.coordinate), size: MKMapSize(width: 0, height: 0)) }
            .reduce(MKMapRect.null) { $0.union($1) }
        // Stops at the same spot never come apart, so open the first instead.
        guard rect.width > 20 || rect.height > 20 else { selection = cluster.pins[0].place; return }
        withAnimation { position = .rect(rect.insetBy(dx: -rect.width * 0.4 - 200, dy: -rect.height * 0.4 - 200)) }
    }

    private func card(tour: Tour, stop: Stop, number: Int) -> some View {
        Button { playing = selection } label: {
            HStack(spacing: 14) {
                StopBadge(number: number)
                VStack(alignment: .leading) {
                    Text(stop.title).font(.headline).lineLimit(2)
                    Text(tour.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.tint)
            }
            .multilineTextAlignment(.leading)
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .tint(Color(tour.accent))
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        .contextMenu {
            Button("Open Tour", systemImage: "headphones") { store.path = [tour.id] }
        }
        .accessibilityLabel("\(stop.title), stop \(number) of \(tour.title)")
        .accessibilityHint("Plays this stop")
    }
}
