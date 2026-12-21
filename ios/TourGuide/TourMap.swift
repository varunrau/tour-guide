import MapKit
import SwiftUI

struct MapScreen: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let tour: Tour
    let basemap: Basemap?
    @State private var selection: String?
    @State private var playing: TourView.StopSelection?
    @State private var location = LocationPermission()
    @State private var tracking = MKUserTrackingMode.none
    @State private var pitched = false
    /// The tour's own map image rather than the streets, when it has one.
    @State private var showsPlan = true
    @Namespace private var pictures

    private var plan: Media? { showsPlan ? tour.mapImage : nil }

    var body: some View {
        NavigationStack {
            Group {
                if let plan {
                    ZoomablePhoto(url: store.url(for: plan, in: tour.id), label: String(localized: "Map of \(tour.title)"), zoomed: .constant(false)) { _ in
                        PlanPins(stops: tour.stops, selection: selection) { id in withAnimation { selection = id } }
                    }
                } else {
                    TourMap(stops: tour.stops, basemap: basemap, offline: !store.isOnline, interactive: true, accent: tour.accent, showsUser: location.granted, tracking: $tracking, pitched: $pitched, selection: $selection)
                        .ignoresSafeArea()
                        .onAppear { location.request() } // a map image can't show where you are
                }
            }
            .safeAreaInset(edge: .bottom) { card }
            .tint(Color(tour.accent))
            .navigationTitle(tour.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") { dismiss() } }
                // In the toolbar rather than on the map, so it sits with Close: beside it on most phones,
                // and under it on an iPhone Duo, where the toolbar runs down the side.
                if plan == nil {
                    ToolbarItem(placement: .topBarTrailing) { locationButton }
                    ToolbarItem(placement: .topBarTrailing) {
                        // As in Maps: tilts the map so buildings stand up.
                        Button { withAnimation { pitched.toggle() } } label: { Text(pitched ? "2D" : "3D").font(.headline) }
                            .accessibilityLabel(pitched ? "Show flat map" : "Show in 3D")
                    }
                }
                // A tour with its own map can still cover several streets, as at a palace and its gardens.
                if tour.mapImage != nil, !tour.isInOnePlace {
                    ToolbarItem(placement: .topBarTrailing) {
                        Picker("Map", selection: $showsPlan) { Text("Plan").tag(true); Text("Streets").tag(false) }
                            .pickerStyle(.segmented).fixedSize()
                    }
                }
            }
            .fullScreenCover(item: $playing) { playing in
                StopPager(tour: tour, startingAt: playing.id) { selection = $0 }
                    .navigationTransition(.zoom(sourceID: "card", in: pictures))
            }
        }
    }

    /// Like Maps: off, then following you, then turning with you as well.
    private var locationButton: some View {
        let (label, icon): (LocalizedStringKey, String) = switch tracking {
        case .follow: ("Follow with heading", "location.fill")
        case .followWithHeading: ("Stop following", "location.north.line.fill")
        default: ("Show my location", "location")
        }
        return Button(label, systemImage: icon) {
            if !location.granted { location.request() }
            tracking = switch tracking { case .none: .follow; case .follow: .followWithHeading; default: .none }
        }
        .contentTransition(.symbolEffect(.replace))
    }

    /// A card for each stop, side by side: swiping to one picks its pin, and picking a pin brings its card.
    @ViewBuilder private var card: some View {
        if selection != nil {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                        let card = stopCard(stop, number: i + 1).containerRelativeFrame(.horizontal)
                        if stop.id == selection { card.opens("card", in: pictures, corner: 26) } else { card }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: Binding { selection } set: { if let id = $0 { selection = id } })
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 12, for: .scrollContent)
            .scrollClipDisabled()
            .fixedSize(horizontal: false, vertical: true) // as tall as the cards, not the screen
        }
    }

    private func stopCard(_ stop: Stop, number: Int) -> some View {
        Button { playing = .init(id: stop.id) } label: {
            HStack(spacing: 14) {
                StopBadge(number: number)
                // Every card keeps room for two lines of each, so they're all one height as you swipe.
                ZStack(alignment: .leading) {
                    VStack {
                        Text(verbatim: " ").font(.headline).lineLimit(2, reservesSpace: true)
                        Text(verbatim: " ").font(.subheadline).lineLimit(2, reservesSpace: true)
                    }
                    .hidden()
                    VStack(alignment: .leading) {
                        Text(stop.title).font(.headline).lineLimit(2)
                        Group { if stop.directions.isEmpty { Text("Open this stop") } else { Text(stop.directions) } }.font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.tint)
            }
            .multilineTextAlignment(.leading)
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        .accessibilityLabel("Stop \(number), \(stop.title)")
    }
}

/// Numbered pins for the stops on a tour's own map image, which fills the space this is given.
struct PlanPins: View {
    let stops: [Stop]
    let selection: String?
    var size = 30.0
    var select: ((String) -> Void)?

    var body: some View {
        GeometryReader { g in
            ForEach(Array(stops.enumerated()), id: \.element.id) { i, stop in
                if let point = stop.mapPoint {
                    let chosen = stop.id == selection
                    let badge = StopBadge(number: i + 1, size: size)
                        .overlay { Circle().strokeBorder(.white, lineWidth: size > 24 ? 2 : 1.5) }
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .scaleEffect(chosen ? 1.3 : 1)
                    Group {
                        if let select {
                            Button { select(stop.id) } label: { badge.frame(width: 44, height: 44).contentShape(.circle) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Stop \(i + 1), \(stop.title)")
                                .accessibilityAddTraits(chosen ? .isSelected : [])
                        } else { badge }
                    }
                    .position(x: point.x * g.size.width, y: point.y * g.size.height)
                    .zIndex(chosen ? 1 : 0)
                }
            }
        }
        .animation(.snappy, value: selection)
    }
}

@Observable
final class LocationPermission: NSObject, CLLocationManagerDelegate {
    private(set) var granted = false
    private let manager = CLLocationManager()

    func request() {
        manager.delegate = self
        manager.requestWhenInUseAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let ok = [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
        Task { @MainActor in granted = ok }
    }
}

/// Apple's map with a connection. Without one, the tour's saved streets, drawn in the same manner.
struct TourMap: View {
    let stops: [Stop]
    let basemap: Basemap?
    let offline: Bool
    let interactive: Bool
    let accent: UIColor
    var showsUser = false
    var tracking: Binding<MKUserTrackingMode> = .constant(.none)
    /// Tilted to show buildings in 3D, set by the 3D button in the toolbar.
    var pitched: Binding<Bool> = .constant(false)
    @Binding var selection: String?

    var body: some View {
        if offline, let basemap {
            OfflineMap(stops: stops, basemap: basemap, interactive: interactive, accent: accent, showsUser: showsUser, tracking: tracking, pitched: pitched, selection: $selection)
        } else {
            AppleMap(stops: stops, interactive: interactive, accent: accent, showsUser: showsUser, tracking: tracking, pitched: pitched, selection: $selection)
        }
    }
}

private struct AppleMap: UIViewRepresentable {
    let stops: [Stop]
    let interactive: Bool
    let accent: UIColor
    var showsUser: Bool
    var tracking: Binding<MKUserTrackingMode>
    var pitched: Binding<Bool>
    @Binding var selection: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        // Realistic elevation brings Apple's 3D buildings and landmarks when the map is tilted.
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: interactive ? .realistic : .flat, emphasisStyle: .muted)
        map.isPitchEnabled = interactive
        map.showsCompass = interactive
        if !interactive { map.accessibilityElementsHidden = true }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.stops != stops { c.show(stops, on: map) }
        if map.showsUserLocation != showsUser { map.showsUserLocation = showsUser }
        if map.userTrackingMode != tracking.wrappedValue { map.setUserTrackingMode(tracking.wrappedValue, animated: true) }
        if (map.camera.pitch > 5) != pitched.wrappedValue, let camera = map.camera.copy() as? MKMapCamera {
            camera.pitch = pitched.wrappedValue ? 60 : 0
            map.setCamera(camera, animated: true)
        }
        // A stop chosen by swiping the cards rather than by tapping its pin.
        let picked = map.selectedAnnotations.compactMap { $0 as? StopPin }.first
        if picked?.id != selection {
            if let pin = map.annotations.compactMap({ $0 as? StopPin }).first(where: { $0.id == selection }) {
                map.selectAnnotation(pin, animated: true)
                map.setCenter(pin.coordinate, animated: true)
            } else if let picked { map.deselectAnnotation(picked, animated: true) }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: AppleMap
        private(set) var stops: [Stop] = []

        init(_ parent: AppleMap) { self.parent = parent }

        /// Dragging the map stops it following, so the button has to hear about it.
        func mapView(_ map: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            let tracking = parent.tracking
            if tracking.wrappedValue != mode { Task { @MainActor in tracking.wrappedValue = mode } }
        }

        /// Tilting with two fingers turns the 3D button on, as in Maps.
        func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) {
            let pitched = parent.pitched, tilted = map.camera.pitch > 5
            if pitched.wrappedValue != tilted { Task { @MainActor in pitched.wrappedValue = tilted } }
        }

        func show(_ stops: [Stop], on map: MKMapView) {
            self.stops = stops
            map.removeAnnotations(map.annotations.filter { $0 is StopPin })
            let pins = stops.enumerated().map { StopPin(stop: $1, number: $0 + 1) }
            map.addAnnotations(pins)
            // Frame the stops, but never closer than about 300 m across.
            var rect = pins.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: .init(width: 1, height: 1))) }
            guard !rect.isNull else { return }
            let least = 300 * MKMapPointsPerMeterAtLatitude(pins[0].coordinate.latitude)
            rect = rect.insetBy(dx: min(0, (rect.width - least) / 2), dy: min(0, (rect.height - least) / 2))
            let edge: CGFloat = parent.interactive ? 60 : 36
            map.setVisibleMapRect(rect, edgePadding: .init(top: edge + 10, left: edge, bottom: edge, right: edge), animated: false)
        }

        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? StopPin else { return nil }
            let view = MKMarkerAnnotationView(annotation: pin, reuseIdentifier: nil)
            view.glyphText = "\(pin.number)"
            view.markerTintColor = parent.accent
            view.glyphTintColor = .systemBackground
            view.displayPriority = .required
            view.zPriority = .max
            view.titleVisibility = parent.interactive ? .adaptive : .hidden
            return view
        }

        func mapView(_ map: MKMapView, didSelect annotation: MKAnnotation) {
            if let pin = annotation as? StopPin { parent.selection = pin.id }
        }

        func mapView(_ map: MKMapView, didDeselect annotation: MKAnnotation) {
            if let pin = annotation as? StopPin, parent.selection == pin.id { parent.selection = nil }
        }
    }
}

private final class StopPin: NSObject, MKAnnotation {
    let id: String
    let number: Int
    let coordinate: CLLocationCoordinate2D
    let title: String?
    init(stop: Stop, number: Int) {
        id = stop.id
        self.number = number
        coordinate = stop.coordinate
        title = stop.title
    }
}
