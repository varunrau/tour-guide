import MapKit
import MapLibre
import SwiftUI

/// The map without a connection: the tour's saved OpenStreetMap tiles, drawn by MapLibre in the manner of
/// Apple's own map, with buildings that stand up when the map is tilted.
struct OfflineMap: UIViewRepresentable {
    let stops: [Stop]
    let basemap: Basemap
    let interactive: Bool
    let accent: UIColor
    var showsUser = false
    var tracking: Binding<MKUserTrackingMode> = .constant(.none)
    var pitched: Binding<Bool> = .constant(false)
    @Binding var selection: String?
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: OfflineStyle.url(for: basemap, dark: colorScheme == .dark))
        map.delegate = context.coordinator
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true // credited below, as the licence asks, without the button
        map.compassView.compassVisibility = interactive ? .adaptive : .hidden
        map.isUserInteractionEnabled = interactive
        map.minimumZoomLevel = Double(basemap.zoom) // the saved tiles hold nothing for farther out
        map.maximumZoomLevel = 19.5
        map.isPitchEnabled = interactive
        map.allowsRotating = interactive

        let credit = UILabel()
        credit.text = Basemap.attribution
        credit.font = .systemFont(ofSize: 10)
        credit.textColor = .secondaryLabel
        credit.translatesAutoresizingMaskIntoConstraints = false
        map.addSubview(credit)
        NSLayoutConstraint.activate([credit.trailingAnchor.constraint(equalTo: map.trailingAnchor, constant: -12),
                                     credit.bottomAnchor.constraint(equalTo: map.safeAreaLayoutGuide.bottomAnchor, constant: -6)])

        context.coordinator.show(stops, on: map)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.stops != stops { c.show(stops, on: map) }
        if map.showsUserLocation != showsUser { map.showsUserLocation = showsUser }
        let mode: MLNUserTrackingMode = switch tracking.wrappedValue { case .follow: .follow; case .followWithHeading: .followWithHeading; default: .none }
        if map.userTrackingMode != mode { map.setUserTrackingMode(mode, animated: true, completionHandler: nil) }
        if (map.camera.pitch > 5) != pitched.wrappedValue {
            let camera = map.camera
            camera.pitch = pitched.wrappedValue ? 55 : 0
            map.setCamera(camera, animated: true)
        }
        // A stop chosen by swiping the cards rather than by tapping its pin.
        let picked = map.selectedAnnotations.compactMap { $0 as? Pin }.first
        if picked?.id != selection {
            if let pin = (map.annotations ?? []).compactMap({ $0 as? Pin }).first(where: { $0.id == selection }) {
                map.selectAnnotation(pin, animated: false, completionHandler: nil)
                map.setCenter(pin.coordinate, animated: true)
            } else if let picked { map.deselectAnnotation(picked, animated: true) }
        }
    }

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: OfflineMap
        private(set) var stops: [Stop] = []

        init(_ parent: OfflineMap) { self.parent = parent }

        func show(_ stops: [Stop], on map: MLNMapView) {
            self.stops = stops
            if let old = map.annotations { map.removeAnnotations(old.filter { $0 is Pin }) }
            let pins = stops.enumerated().map { Pin(stop: $1, number: $0 + 1) }
            map.addAnnotations(pins)
            guard let first = pins.first else { return }
            // Frame the stops, but never closer than about 300 m across.
            var south = first.coordinate.latitude, north = south, west = first.coordinate.longitude, east = west
            for pin in pins {
                south = min(south, pin.coordinate.latitude); north = max(north, pin.coordinate.latitude)
                west = min(west, pin.coordinate.longitude); east = max(east, pin.coordinate.longitude)
            }
            let least = 150 / 111_000.0, wide = least / max(0.2, cos(south * .pi / 180))
            let (midLat, midLng) = ((south + north) / 2, (west + east) / 2)
            south = min(south, midLat - least); north = max(north, midLat + least)
            west = min(west, midLng - wide); east = max(east, midLng + wide)
            let edge: CGFloat = parent.interactive ? 60 : 36
            map.setVisibleCoordinateBounds(MLNCoordinateBounds(sw: .init(latitude: south, longitude: west), ne: .init(latitude: north, longitude: east)),
                                           edgePadding: .init(top: edge + 10, left: edge, bottom: edge, right: edge), animated: false, completionHandler: nil)
        }

        func mapView(_ map: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            guard let pin = annotation as? Pin else { return nil }
            return PinView(pin: pin, accent: parent.accent)
        }

        func mapView(_ map: MLNMapView, didSelect annotation: MLNAnnotation) {
            if let pin = annotation as? Pin, parent.interactive { parent.selection = pin.id }
        }

        func mapView(_ map: MLNMapView, didDeselect annotation: MLNAnnotation) {
            if let pin = annotation as? Pin, parent.selection == pin.id { parent.selection = nil }
        }

        /// Dragging the map stops it following, so the button has to hear about it.
        func mapView(_ map: MLNMapView, didChange mode: MLNUserTrackingMode, animated: Bool) {
            let tracking = parent.tracking
            let kind: MKUserTrackingMode = switch mode { case .follow: .follow; case .followWithHeading, .followWithCourse: .followWithHeading; default: .none }
            if tracking.wrappedValue != kind { Task { @MainActor in tracking.wrappedValue = kind } }
        }

        /// Tilting with two fingers turns the 3D button on, as in Maps.
        func mapView(_ map: MLNMapView, regionDidChangeAnimated animated: Bool) {
            let pitched = parent.pitched, tilted = map.camera.pitch > 5
            if pitched.wrappedValue != tilted { Task { @MainActor in pitched.wrappedValue = tilted } }
        }
    }
}

private final class Pin: NSObject, MLNAnnotation {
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

/// A stop's number in a circle of the tour's colour, like the pins on a tour's own map image.
private final class PinView: MLNAnnotationView {
    init(pin: Pin, accent: UIColor) {
        super.init(reuseIdentifier: nil)
        frame = CGRect(x: 0, y: 0, width: 34, height: 34)
        let badge = UILabel(frame: bounds)
        badge.text = "\(pin.number)"
        badge.textAlignment = .center
        badge.font = .systemFont(ofSize: 16, weight: .heavy)
        badge.textColor = .white
        badge.backgroundColor = accent
        badge.layer.cornerRadius = 17
        badge.layer.borderColor = UIColor.white.cgColor
        badge.layer.borderWidth = 2.5
        badge.clipsToBounds = true
        addSubview(badge)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        scalesWithViewingDistance = false
        isAccessibilityElement = true
        accessibilityLabel = pin.title
        accessibilityValue = String(localized: "Stop \(pin.number)")
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        UIView.animate(withDuration: animated ? 0.25 : 0) { self.transform = selected ? CGAffineTransform(scaleX: 1.3, y: 1.3) : .identity }
        layer.zPosition = selected ? 1 : 0
        accessibilityTraits = selected ? [.button, .selected] : .button
    }
}

/// A MapLibre style for the OpenMapTiles schema that OpenFreeMap serves, set to look like Apple's map:
/// soft ground, roads with fine edges that widen as you zoom in, pale arterial roads, white plazas,
/// buildings that rise in 3D, and names that follow their streets.
nonisolated enum OfflineStyle {
    private struct Palette {
        let ground, park, plaza, water, building, path, rail, road, roadEdge, major, majorEdge: String
        let roadText, waterText, parkText, areaText: String
        static let light = Palette(ground: "#F6F4EF", park: "#CDEBBF", plaza: "#FBFAF7", water: "#9FD3F4", building: "#ECE9E3",
                                   path: "#E3DED5", rail: "#BDB8B0", road: "#FFFFFF", roadEdge: "#DDD8CF", major: "#FFEDB0", majorEdge: "#E6CB82",
                                   roadText: "#5B5B60", waterText: "#2F79B3", parkText: "#3B7A39", areaText: "#8E8E93")
        static let dark = Palette(ground: "#1F2023", park: "#1F3324", plaza: "#28292D", water: "#173049", building: "#2E2F34",
                                  path: "#38393E", rail: "#4E4F55", road: "#46474C", roadEdge: "#2A2B2F", major: "#5D5848", majorEdge: "#2E2D2A",
                                  roadText: "#C9C9CE", waterText: "#76AEDD", parkText: "#86BF84", areaText: "#8E8E93")
    }

    /// Writes the style for a tour's saved tiles and returns where it is.
    static func url(for basemap: Basemap, dark: Bool) -> URL {
        let file = URL.cachesDirectory.appending(path: "OfflineStyles/\(basemap.folder.lastPathComponent)-\(dark ? "dark" : "light").json")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: style(for: basemap, dark: dark)) { try? data.write(to: file, options: .atomic) }
        return file
    }

    static func style(for basemap: Basemap, dark: Bool) -> [String: Any] {
        let p = dark ? Palette.dark : .light
        let tiles = basemap.folder.appending(path: "map-").absoluteString + "{z}-{x}-{y}.pbf"
        let glyphs = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appending(path: "Glyphs").absoluteString + "/{fontstack}/{range}.pbf"

        /// Widths in points at each zoom, doubling with every step in, as things on the ground do.
        func widths(_ stops: [(Double, Double)]) -> [Any] { ["interpolate", ["exponential", 2], ["zoom"]] + stops.flatMap { [$0.0, $0.1] } }
        func layer(_ id: String, _ type: String, _ sourceLayer: String?, filter: [Any]? = nil, minzoom: Double? = nil,
                   paint: [String: Any] = [:], layout: [String: Any] = [:]) -> [String: Any] {
            var l: [String: Any] = ["id": id, "type": type, "paint": paint, "layout": layout]
            if let sourceLayer { l["source"] = "map"; l["source-layer"] = sourceLayer }
            if let filter { l["filter"] = filter }
            if let minzoom { l["minzoom"] = minzoom }
            return l
        }
        let notTunnel: [Any] = ["!=", ["get", "brunnel"], "tunnel"]
        func classes(_ names: [String]) -> [Any] { ["match", ["get", "class"], names, true, false] }

        // Roads by size: their class in the tiles, how wide they are, and whether they're arterial.
        let roads: [(name: String, classes: [String], widths: [(Double, Double)], arterial: Bool)] = [
            ("service", ["service", "track"], [(14, 0.8), (16, 3.5), (18, 14)], false),
            ("minor", ["minor", "busway"], [(13, 0.8), (14, 1.6), (16, 6), (18, 24)], false),
            ("street", ["secondary", "tertiary"], [(12, 1.2), (14, 2.6), (16, 9), (18, 34)], false),
            ("major", ["motorway", "trunk", "primary"], [(12, 1.8), (14, 3.6), (16, 12), (18, 46)], true),
        ]
        var layers: [[String: Any]] = [
            layer("ground", "background", nil, paint: ["background-color": p.ground]),
            layer("park", "fill", "landcover", filter: classes(["grass", "wood"]), paint: ["fill-color": p.park]),
            layer("park-use", "fill", "landuse", filter: classes(["pitch", "playground", "cemetery", "park", "garden"]), paint: ["fill-color": p.park]),
            layer("plaza", "fill", "transportation", filter: ["all", ["==", ["geometry-type"], "Polygon"],
                                                              ["any", ["match", ["get", "subclass"], ["pedestrian", "footway"], true, false], classes(["bridge", "pier"])]],
                  paint: ["fill-color": p.plaza]),
            layer("water", "fill", "water", paint: ["fill-color": p.water]),
            layer("path", "line", "transportation", filter: ["all", ["==", ["geometry-type"], "LineString"], classes(["path"]), notTunnel,
                                                             ["!", ["match", ["get", "subclass"], ["corridor", "platform"], true, false]]],
                  paint: ["line-color": p.path, "line-width": widths([(14, 0.6), (16, 1.6), (18, 5)])], layout: ["line-cap": "round", "line-join": "round"]),
            layer("rail", "line", "transportation", filter: ["all", classes(["rail"]), notTunnel],
                  paint: ["line-color": p.rail, "line-width": widths([(14, 1), (18, 3)]), "line-dasharray": [2, 2]]),
        ]
        // Every edge first, then every road on top, so roads meet cleanly where they cross.
        for road in roads {
            layers.append(layer("\(road.name)-edge", "line", "transportation", filter: ["all", ["==", ["geometry-type"], "LineString"], classes(road.classes), notTunnel],
                                paint: ["line-color": road.arterial ? p.majorEdge : p.roadEdge, "line-width": widths(road.widths.map { ($0.0, $0.1 + max(1.2, $0.1 * 0.12) * 2) })],
                                layout: ["line-cap": "round", "line-join": "round"]))
        }
        for road in roads {
            layers.append(layer(road.name, "line", "transportation", filter: ["all", ["==", ["geometry-type"], "LineString"], classes(road.classes), notTunnel],
                                paint: ["line-color": road.arterial ? p.major : p.road, "line-width": widths(road.widths)],
                                layout: ["line-cap": "round", "line-join": "round"]))
        }
        layers += [
            // Buildings stand up when the map is tilted, and look like flat footprints when it isn't.
            layer("building", "fill-extrusion", "building", minzoom: 13, paint: [
                "fill-extrusion-color": p.building,
                "fill-extrusion-height": ["coalesce", ["get", "render_height"], 6],
                "fill-extrusion-base": ["coalesce", ["get", "render_min_height"], 0],
                "fill-extrusion-opacity": 0.92,
                "fill-extrusion-vertical-gradient": true,
            ]),
            layer("area-name", "symbol", "place", filter: classes(["neighbourhood", "quarter", "suburb"]), paint: [
                "text-color": p.areaText, "text-halo-color": p.ground, "text-halo-width": 1.5,
            ], layout: [
                "text-field": ["get", "name"], "text-font": ["Noto Sans Bold"], "text-size": 11, "text-transform": "uppercase", "text-letter-spacing": 0.12,
                "text-max-width": 8,
            ]),
            layer("water-name", "symbol", "water_name", paint: [
                "text-color": p.waterText, "text-halo-color": p.ground, "text-halo-width": 1.2,
            ], layout: ["text-field": ["get", "name"], "text-font": ["Noto Sans Italic"], "text-size": 12, "text-max-width": 8]),
            layer("park-name", "symbol", "park", minzoom: 14, paint: [
                "text-color": p.parkText, "text-halo-color": p.ground, "text-halo-width": 1.2,
            ], layout: ["text-field": ["get", "name"], "text-font": ["Noto Sans Bold"], "text-size": 12, "text-max-width": 8]),
            layer("road-name", "symbol", "transportation_name", filter: ["!", ["match", ["get", "subclass"], ["corridor", "platform"], true, false]], minzoom: 14, paint: [
                "text-color": p.roadText, "text-halo-color": p.ground, "text-halo-width": 1.5,
            ], layout: [
                "text-field": ["get", "name"],
                "text-font": ["match", ["get", "class"], ["motorway", "trunk", "primary", "secondary", "tertiary"], ["literal", ["Noto Sans Bold"]], ["literal", ["Noto Sans Regular"]]],
                "text-size": ["interpolate", ["linear"], ["zoom"], 14, 11, 18, 14],
                "symbol-placement": "line", "text-rotation-alignment": "map", "text-pitch-alignment": "viewport",
                "symbol-sort-key": ["match", ["get", "class"], ["motorway", "trunk", "primary"], 0, ["secondary", "tertiary"], 1, 2],
            ]),
        ]
        return [
            "version": 8,
            "glyphs": glyphs,
            "light": ["anchor": "viewport", "color": "#FFFFFF", "intensity": dark ? 0.25 : 0.35, "position": [1.2, 210, 40]],
            "sources": ["map": [
                "type": "vector", "tiles": [tiles], "minzoom": basemap.zoom, "maxzoom": basemap.zoom,
                "attribution": Basemap.attribution,
            ] as [String: Any]],
            "layers": layers,
        ]
    }
}
