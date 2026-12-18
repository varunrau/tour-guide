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
    /// The tour's own map image rather than the streets, when it has one.
    @State private var showsPlan = true
    @Namespace private var pictures

    private var plan: Media? { showsPlan ? tour.mapImage : nil }

    var body: some View {
        NavigationStack {
            Group {
                if let plan {
                    ZoomablePhoto(url: store.url(for: plan, in: tour.id), label: "Map of \(tour.title)", zoomed: .constant(false)) { _ in
                        PlanPins(stops: tour.stops, selection: selection) { id in withAnimation { selection = id } }
                    }
                } else {
                    TourMap(stops: tour.stops, basemap: basemap, offline: !store.isOnline, interactive: true, accent: tour.accent, showsUser: location.granted, tracking: $tracking, selection: $selection)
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
        let (label, icon): (String, String) = switch tracking {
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
                        Text(stop.directions.isEmpty ? "Open this stop" : stop.directions).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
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

/// Apple's map when online. Offline, the same map view draws the tour's own saved streets instead.
struct TourMap: UIViewRepresentable {
    let stops: [Stop]
    let basemap: Basemap?
    let offline: Bool
    let interactive: Bool
    let accent: UIColor
    var showsUser = false
    /// Whether the map follows you, set by the location button in the toolbar.
    var tracking: Binding<MKUserTrackingMode> = .constant(.none)
    @Binding var selection: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = StopsMapView()
        map.isPreview = !interactive
        map.delegate = context.coordinator
        map.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
        map.isPitchEnabled = false
        map.showsCompass = interactive
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.stops != stops { c.show(stops, on: map) }
        c.setOffline(offline && basemap != nil ? basemap : nil, on: map)
        if map.showsUserLocation != showsUser { map.showsUserLocation = showsUser }
        if map.userTrackingMode != tracking.wrappedValue { map.setUserTrackingMode(tracking.wrappedValue, animated: true) }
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
        var parent: TourMap
        private(set) var stops: [Stop] = []
        private var offlineOverlays: [MKOverlay] = []
        private var labels: [PlaceLabel] = []
        private var credit: UILabel?

        init(_ parent: TourMap) { self.parent = parent }

        /// Dragging the map stops it following, so the button has to hear about it.
        func mapView(_ map: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            let tracking = parent.tracking
            if tracking.wrappedValue != mode { Task { @MainActor in tracking.wrappedValue = mode } }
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

        func setOffline(_ basemap: Basemap?, on map: MKMapView) {
            guard (basemap != nil) != !offlineOverlays.isEmpty else { return }
            map.removeOverlays(offlineOverlays)
            map.removeAnnotations(labels)
            credit?.removeFromSuperview()
            map.pointOfInterestFilter = basemap == nil ? .includingAll : .excludingAll
            offlineOverlays = []; labels = []; credit = nil
            guard let basemap else { return }

            // Combining each kind into one overlay keeps thousands of buildings fast.
            let blank = BlankTiles(urlTemplate: nil)
            blank.canReplaceMapContent = true
            var overlays: [MKOverlay] = [blank]
            for kind in [Basemap.Kind.park, .water, .building] {
                let shapes = (basemap.areas[kind] ?? []).map { shape in
                    MKPolygon(coordinates: shape.outline, count: shape.outline.count,
                              interiorPolygons: shape.holes.map { MKPolygon(coordinates: $0, count: $0.count) })
                }
                if !shapes.isEmpty { overlays.append(Shapes(shapes, kind: kind)) }
            }
            for kind in [Basemap.Kind.path, .road, .rail] {
                let lines = (basemap.lines[kind] ?? []).map { MKPolyline(coordinates: $0, count: $0.count) }
                if !lines.isEmpty { overlays.append(Lines(lines, kind: kind)) }
            }
            offlineOverlays = overlays
            map.addOverlays(overlays, level: .aboveRoads)

            if parent.interactive { // street names only clutter the small preview
                labels = basemap.labels.map(PlaceLabel.init)
                map.addAnnotations(labels)
            }

            let label = UILabel()
            label.text = Basemap.attribution
            label.font = .systemFont(ofSize: 10)
            label.textColor = .secondaryLabel
            label.translatesAutoresizingMaskIntoConstraints = false
            map.addSubview(label)
            NSLayoutConstraint.activate([label.trailingAnchor.constraint(equalTo: map.trailingAnchor, constant: -12),
                                         label.bottomAnchor.constraint(equalTo: map.safeAreaLayoutGuide.bottomAnchor, constant: -6)])
            credit = label
        }

        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            switch overlay {
            case let tiles as MKTileOverlay: return MKTileOverlayRenderer(tileOverlay: tiles)
            case let shapes as Shapes:
                let r = MKMultiPolygonRenderer(multiPolygon: shapes)
                r.fillColor = switch shapes.kind {
                case .water: UIColor(light: 0xA9D3E8, dark: 0x1D3F52)
                case .park: UIColor(light: 0xCFE6CB, dark: 0x1E3626)
                default: UIColor(light: 0xDAD6CD, dark: 0x36403D)
                }
                return r
            case let lines as Lines:
                let r = MKMultiPolylineRenderer(multiPolyline: lines)
                r.lineCap = .round
                switch lines.kind {
                case .road: r.strokeColor = UIColor(light: 0xFFFFFF, dark: 0x57635F); r.lineWidth = 5
                case .rail: r.strokeColor = UIColor(light: 0x9C9C9C, dark: 0x777777); r.lineWidth = 1.5
                default: r.strokeColor = UIColor(light: 0xB9A88C, dark: 0x6B6250); r.lineWidth = 1; r.lineDashPattern = [2, 3]
                }
                return r
            default: return MKOverlayRenderer(overlay: overlay)
            }
        }

        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let pin = annotation as? StopPin {
                let view = MKMarkerAnnotationView(annotation: pin, reuseIdentifier: nil)
                view.glyphText = "\(pin.number)"
                view.markerTintColor = parent.accent
                view.glyphTintColor = .systemBackground
                view.displayPriority = .required
                view.zPriority = .max
                view.titleVisibility = parent.interactive ? .adaptive : .hidden
                return view
            }
            if let place = annotation as? PlaceLabel {
                let view = MKAnnotationView(annotation: place, reuseIdentifier: nil)
                let label = UILabel()
                label.text = place.name
                label.font = .systemFont(ofSize: 11, weight: .medium)
                label.textColor = .secondaryLabel
                label.sizeToFit()
                view.frame = label.bounds
                view.addSubview(label)
                view.displayPriority = .defaultLow
                view.collisionMode = .rectangle
                view.isEnabled = false
                return view
            }
            return nil
        }

        func mapView(_ map: MKMapView, didSelect annotation: MKAnnotation) {
            if let pin = annotation as? StopPin { parent.selection = pin.id }
        }

        func mapView(_ map: MKMapView, didDeselect annotation: MKAnnotation) {
            if let pin = annotation as? StopPin, parent.selection == pin.id { parent.selection = nil }
        }
    }
}

/// Offline maps have a label for every street, and listing them all for VoiceOver takes many seconds.
/// Only the stops are worth reading out.
private final class StopsMapView: MKMapView {
    var isPreview = false

    override var accessibilityElements: [Any]? {
        get {
            if isPreview { return [] }
            guard annotations.contains(where: { $0 is PlaceLabel }) else { return super.accessibilityElements }
            let pins = annotations.compactMap { $0 as? StopPin }.sorted { $0.number < $1.number }
            return pins.compactMap { view(for: $0) }
        }
        set { super.accessibilityElements = newValue }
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

private final class PlaceLabel: NSObject, MKAnnotation {
    let name: String
    let coordinate: CLLocationCoordinate2D
    init(_ label: Basemap.Label) {
        name = label.name
        coordinate = label.coordinate
    }
}

nonisolated private final class Shapes: MKMultiPolygon {
    let kind: Basemap.Kind
    init(_ polygons: [MKPolygon], kind: Basemap.Kind) { self.kind = kind; super.init(polygons) }
}

nonisolated private final class Lines: MKMultiPolyline {
    let kind: Basemap.Kind
    init(_ lines: [MKPolyline], kind: Basemap.Kind) { self.kind = kind; super.init(lines) }
}

/// Plain ground that covers Apple's map, which is empty without a connection. MapKit loads tiles off the main thread.
nonisolated private final class BlankTiles: MKTileOverlay {
    private static func tile(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { color.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
    }
    private static let light = tile(UIColor(red: 0.95, green: 0.945, blue: 0.925, alpha: 1))
    private static let dark = tile(UIColor(red: 0.09, green: 0.125, blue: 0.115, alpha: 1))
    private let isDark = UITraitCollection.current.userInterfaceStyle == .dark

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, (any Error)?) -> Void) {
        result(isDark ? Self.dark : Self.light, nil)
    }
}

private extension UIColor {
    convenience init(light: Int, dark: Int) {
        func color(_ hex: Int) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let (l, d) = (color(light), color(dark))
        self.init { @Sendable in $0.userInterfaceStyle == .dark ? d : l }
    }
}
