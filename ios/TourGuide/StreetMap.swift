import MapKit
import MapLibre
import SwiftUI

/// The streets around a tour in its ticket's colours, drawn by MapLibre from OpenStreetMap tiles, with
/// buildings that stand up when the map is tilted. Apple's map can't be recoloured, or saved for offline use.
struct StreetMap: UIViewRepresentable {
    let stops: [Stop]
    /// The tour's saved streets, for when there's no connection. Nil for the whole world, live.
    let basemap: Basemap?
    let color: TicketColor
    var showsUser = false
    var tracking: Binding<MKUserTrackingMode> = .constant(.none)
    var pitched: Binding<Bool> = .constant(false)
    @Binding var selection: String?
    @Environment(\.colorScheme) private var colorScheme

    private var style: URL { StreetStyle.url(for: basemap, color: color, dark: colorScheme == .dark) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = FramedMap(frame: .zero, styleURL: style)
        map.delegate = context.coordinator
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true // credited below, as the licence asks, without the button
        map.compassView.compassVisibility = .adaptive
        map.minimumZoomLevel = basemap.map { Double($0.zoom) } ?? 2 // saved tiles hold nothing for farther out
        map.maximumZoomLevel = 19.5

        let credit = UILabel()
        credit.text = Basemap.attribution
        credit.font = .systemFont(ofSize: 10)
        let (light, dark) = (UIColor(StreetStyle.Palette(color, dark: false).text), UIColor(StreetStyle.Palette(color, dark: true).text))
        credit.textColor = UIColor { ($0.userInterfaceStyle == .dark ? dark : light).withAlphaComponent(0.7) }
        credit.translatesAutoresizingMaskIntoConstraints = false
        map.addSubview(credit)
        NSLayoutConstraint.activate([credit.trailingAnchor.constraint(equalTo: map.trailingAnchor, constant: -12),
                                     credit.bottomAnchor.constraint(equalTo: map.safeAreaLayoutGuide.bottomAnchor, constant: -6)])

        context.coordinator.show(stops, on: map)
        map.onFirstLayout = { [weak map, c = context.coordinator] in if let map { c.frame(on: map) } }
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if map.styleURL != style { map.styleURL = style }
        if c.stops != stops { c.show(stops, on: map) }
        if map.showsUserLocation != showsUser { map.showsUserLocation = showsUser }
        let mode: MLNUserTrackingMode = switch tracking.wrappedValue { case .follow: .follow; case .followWithHeading: .followWithHeading; default: .none }
        if map.userTrackingMode != mode { map.setUserTrackingMode(mode, animated: true, completionHandler: nil) }
        if (map.camera.pitch > 5) != pitched.wrappedValue {
            let camera = map.camera
            let distance = camera.viewingDistance
            camera.pitch = pitched.wrappedValue ? 55 : 0
            camera.viewingDistance = distance // or tilting zooms out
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
        var parent: StreetMap
        private(set) var stops: [Stop] = []

        init(_ parent: StreetMap) { self.parent = parent }

        func show(_ stops: [Stop], on map: MLNMapView) {
            self.stops = stops
            if let old = map.annotations { map.removeAnnotations(old.filter { $0 is Pin }) }
            let pins = stops.enumerated().map { Pin(stop: $1, number: $0 + 1) }
            map.addAnnotations(pins)
            frame(on: map)
        }

        func frame(on map: MLNMapView) {
            let pins = (map.annotations ?? []).compactMap { $0 as? Pin }
            guard !map.bounds.isEmpty, let first = pins.first else { return }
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
            // The buttons run down the side on an iPhone Duo.
            let edge = 60.0, sides = map.safeAreaInsets
            map.setVisibleCoordinateBounds(MLNCoordinateBounds(sw: .init(latitude: south, longitude: west), ne: .init(latitude: north, longitude: east)),
                                           edgePadding: .init(top: edge + 10, left: edge + sides.left, bottom: edge, right: edge + sides.right), animated: false, completionHandler: nil)
        }

        func mapView(_ map: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            guard let pin = annotation as? Pin else { return nil }
            return PinView(pin: pin, color: parent.color)
        }

        func mapView(_ map: MLNMapView, didSelect annotation: MLNAnnotation) {
            if let pin = annotation as? Pin { parent.selection = pin.id }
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

/// Says when it first has a size, as stops can't be framed before then.
private final class FramedMap: MLNMapView {
    var onFirstLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !bounds.isEmpty, window != nil, let framed = onFirstLayout else { return }
        onFirstLayout = nil
        framed()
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

/// A stop's number in a circle, as on the ticket: white for the one chosen.
private final class PinView: MLNAnnotationView {
    private let badge: UILabel
    private let color: TicketColor

    init(pin: Pin, color: TicketColor) {
        self.color = color
        badge = UILabel(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
        super.init(reuseIdentifier: nil)
        frame = badge.frame
        badge.text = "\(pin.number)"
        badge.textAlignment = .center
        badge.font = .systemFont(ofSize: 16, weight: .heavy)
        badge.layer.cornerRadius = 17
        badge.layer.borderColor = UIColor(color.line).cgColor
        badge.layer.borderWidth = 2.5
        badge.clipsToBounds = true
        addSubview(badge)
        paint(chosen: false)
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

    private func paint(chosen: Bool) {
        badge.backgroundColor = UIColor(chosen ? .white : color.paper)
        badge.textColor = UIColor(chosen ? color.numeral : color.line)
    }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        UIView.animate(withDuration: animated ? 0.25 : 0) { self.transform = selected ? CGAffineTransform(scaleX: 1.3, y: 1.3) : .identity }
        paint(chosen: selected)
        layer.zPosition = selected ? 1 : 0
        accessibilityTraits = selected ? [.button, .selected] : .button
    }
}

/// A MapLibre style for the OpenMapTiles schema that OpenFreeMap serves, in the shades of a ticket:
/// roads with fine edges that widen as you zoom in, arterial roads that stand out, pale plazas,
/// buildings that rise in 3D, and names that follow their streets.
nonisolated enum StreetStyle {
    struct Palette {
        let ground, park, plaza, water, building, path, rail, road, roadEdge, major, majorEdge, text, waterText, parkText, faint: RGB

        init(_ c: TicketColor, dark: Bool) {
            if dark {
                let night = RGB(hex: "#0f0d0c")!
                func shade(_ amount: Double) -> RGB { c.paper.mixed(with: night, amount) }
                ground = shade(0.84); park = shade(0.7); water = shade(0.5); building = shade(0.77)
                road = shade(0.58).mixed(with: .white, 0.06); roadEdge = shade(0.9); plaza = shade(0.79); path = shade(0.62); rail = shade(0.55)
                major = shade(0.4).mixed(with: .white, 0.1); majorEdge = shade(0.9)
                text = c.paper.mixed(with: .white, 0.8); waterText = text; parkText = text; faint = c.paper.mixed(with: .white, 0.5)
            } else {
                let ink = RGB(hex: "#120806")!
                func tint(_ amount: Double) -> RGB { c.paper.mixed(with: .white, amount) }
                ground = tint(0.8); park = tint(0.6); water = tint(0.35); building = tint(0.7)
                road = tint(0.98); roadEdge = tint(0.66); plaza = tint(0.88); path = tint(0.93); rail = tint(0.45)
                major = .white; majorEdge = tint(0.45)
                text = c.paper.mixed(with: ink, 0.84); waterText = text; parkText = text; faint = c.paper.mixed(with: ink, 0.6)
            }
        }
    }

    @MainActor private static var written: Set<URL> = []

    /// Where the style for a tour's saved tiles, or live ones, is. Written the first time it's needed since launch.
    @MainActor static func url(for basemap: Basemap?, color: TicketColor, dark: Bool) -> URL {
        let file = URL.cachesDirectory.appending(path: "MapStyles/\(basemap?.folder.lastPathComponent ?? "live")-\(color.paper.hex.dropFirst())-\(dark ? "dark" : "light").json")
        guard !written.contains(file) || !FileManager.default.fileExists(atPath: file.path) else { return file }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: style(for: basemap, color: color, dark: dark)), (try? data.write(to: file, options: .atomic)) != nil { written.insert(file) }
        return file
    }

    static func style(for basemap: Basemap?, color: TicketColor, dark: Bool) -> [String: Any] {
        let p = Palette(color, dark: dark)
        let source: [String: Any], glyphs: String
        if let basemap {
            source = ["type": "vector", "tiles": [basemap.folder.appending(path: "map-").absoluteString + "{z}-{x}-{y}.pbf"],
                      "minzoom": basemap.zoom, "maxzoom": basemap.zoom, "attribution": Basemap.attribution]
            glyphs = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appending(path: "Glyphs").absoluteString + "/{fontstack}/{range}.pbf"
        } else {
            source = ["type": "vector", "url": "https://tiles.openfreemap.org/planet"]
            glyphs = "https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf"
        }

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
            layer("ground", "background", nil, paint: ["background-color": p.ground.hex]),
            layer("park", "fill", "landcover", filter: classes(["grass", "wood"]), paint: ["fill-color": p.park.hex]),
            layer("park-use", "fill", "landuse", filter: classes(["pitch", "playground", "cemetery", "park", "garden"]), paint: ["fill-color": p.park.hex]),
            layer("plaza", "fill", "transportation", filter: ["all", ["==", ["geometry-type"], "Polygon"],
                                                              ["any", ["match", ["get", "subclass"], ["pedestrian", "footway"], true, false], classes(["bridge", "pier"])]],
                  paint: ["fill-color": p.plaza.hex]),
            layer("water", "fill", "water", paint: ["fill-color": p.water.hex]),
            layer("path", "line", "transportation", filter: ["all", ["==", ["geometry-type"], "LineString"], classes(["path"]), notTunnel,
                                                             ["!", ["match", ["get", "subclass"], ["corridor", "platform"], true, false]]],
                  paint: ["line-color": p.path.hex, "line-width": widths([(14, 0.6), (16, 1.6), (18, 5)])], layout: ["line-cap": "round", "line-join": "round"]),
            layer("rail", "line", "transportation", filter: ["all", classes(["rail"]), notTunnel],
                  paint: ["line-color": p.rail.hex, "line-width": widths([(14, 1), (18, 3)]), "line-dasharray": [2, 2]]),
        ]
        // Every edge first, then every road on top, so roads meet cleanly where they cross.
        for road in roads {
            layers.append(layer("\(road.name)-edge", "line", "transportation", filter: ["all", ["==", ["geometry-type"], "LineString"], classes(road.classes), notTunnel],
                                paint: ["line-color": (road.arterial ? p.majorEdge : p.roadEdge).hex, "line-width": widths(road.widths.map { ($0.0, $0.1 + max(1.2, $0.1 * 0.12) * 2) })],
                                layout: ["line-cap": "round", "line-join": "round"]))
        }
        for road in roads {
            layers.append(layer(road.name, "line", "transportation", filter: ["all", ["==", ["geometry-type"], "LineString"], classes(road.classes), notTunnel],
                                paint: ["line-color": (road.arterial ? p.major : p.road).hex, "line-width": widths(road.widths)],
                                layout: ["line-cap": "round", "line-join": "round"]))
        }
        layers += [
            // Buildings stand up when the map is tilted, and look like flat footprints when it isn't.
            layer("building", "fill-extrusion", "building", minzoom: 13, paint: [
                "fill-extrusion-color": p.building.hex,
                "fill-extrusion-height": ["coalesce", ["get", "render_height"], 6],
                "fill-extrusion-base": ["coalesce", ["get", "render_min_height"], 0],
                "fill-extrusion-opacity": 0.92,
                "fill-extrusion-vertical-gradient": true,
            ]),
            layer("area-name", "symbol", "place", filter: classes(["neighbourhood", "quarter", "suburb"]), paint: [
                "text-color": p.faint.hex, "text-halo-color": p.ground.hex, "text-halo-width": 1.5,
            ], layout: [
                "text-field": ["get", "name"], "text-font": ["Noto Sans Bold"], "text-size": 11, "text-transform": "uppercase", "text-letter-spacing": 0.12,
                "text-max-width": 8,
            ]),
            layer("place-name", "symbol", "place", filter: classes(["city", "town", "village"]), paint: [
                "text-color": p.text.hex, "text-halo-color": p.ground.hex, "text-halo-width": 1.5,
            ], layout: ["text-field": ["get", "name"], "text-font": ["Noto Sans Bold"], "text-size": 14, "text-max-width": 8, "symbol-sort-key": ["get", "rank"]]),
            layer("water-name", "symbol", "water_name", paint: [
                "text-color": p.waterText.hex, "text-halo-color": p.ground.hex, "text-halo-width": 1.2,
            ], layout: ["text-field": ["get", "name"], "text-font": ["Noto Sans Italic"], "text-size": 12, "text-max-width": 8]),
            layer("park-name", "symbol", "park", minzoom: 14, paint: [
                "text-color": p.parkText.hex, "text-halo-color": p.ground.hex, "text-halo-width": 1.2,
            ], layout: ["text-field": ["get", "name"], "text-font": ["Noto Sans Bold"], "text-size": 12, "text-max-width": 8]),
            layer("road-name", "symbol", "transportation_name", filter: ["!", ["match", ["get", "subclass"], ["corridor", "platform"], true, false]], minzoom: 14, paint: [
                "text-color": p.text.hex, "text-halo-color": p.ground.hex, "text-halo-width": 1.5,
            ], layout: [
                "text-field": ["get", "name"],
                "text-font": ["match", ["get", "class"], ["motorway", "trunk", "primary", "secondary", "tertiary"], ["literal", ["Noto Sans Bold"]], ["literal", ["Noto Sans Regular"]]],
                "text-size": ["interpolate", ["linear"], ["zoom"], 14, 11, 18, 14],
                "symbol-placement": "line", "text-rotation-alignment": "map", "text-pitch-alignment": "viewport",
                "symbol-sort-key": ["match", ["get", "class"], ["motorway", "trunk", "primary"], 0, ["secondary", "tertiary"], 1, 2],
            ]),
            // Stations and sights, to find your way by.
            layer("sight-name", "symbol", "poi", filter: ["any", classes(["railway", "museum", "attraction", "castle", "art_gallery"])], minzoom: 15, paint: [
                "text-color": p.faint.hex, "text-halo-color": p.ground.hex, "text-halo-width": 1.2,
            ], layout: ["text-field": ["get", "name"], "text-font": ["Noto Sans Bold"], "text-size": 11, "text-max-width": 8, "symbol-sort-key": ["get", "rank"]]),
        ]
        return [
            "version": 8,
            "glyphs": glyphs,
            "light": ["anchor": "viewport", "color": "#FFFFFF", "intensity": dark ? 0.25 : 0.35, "position": [1.2, 210, 40]],
            "sources": ["map": source],
            "layers": layers,
        ]
    }
}
