import MapKit
import SwiftUI

/// Every stop of every tour in the library on one map, each in its tour's colour.
struct LibraryMap: View {
    @Environment(Store.self) private var store
    @State private var selection: Place?
    @State private var playing: Place?
    @State private var location = LocationPermission()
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

    var body: some View {
        let tours = tours
        Map(initialPosition: .automatic, selection: $selection) {
            if location.granted { UserAnnotation() }
            ForEach(pins(tours)) { pin in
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
            }
        }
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
