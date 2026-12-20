import CoreGraphics
import CoreText
import MapKit
#if canImport(UIKit)
import UIKit
private typealias PlatformFont = UIFont
#else
import AppKit
private typealias PlatformFont = NSFont
#endif

/// Draws a saved basemap in the manner of Apple's own map: soft ground, roads with fine edges that widen as
/// you zoom in, and pale buildings. Only Core Graphics, so it draws the same on a Mac for previews.
nonisolated struct BasemapArt: @unchecked Sendable { // CGPaths never change once made
    struct Palette {
        let ground, park, plaza, water, building, buildingEdge, path, rail: CGColor
        let road, roadEdge, major, majorEdge: CGColor
        let roadText, waterText, parkText, areaText, halo: CGColor

        static let light = Palette(
            ground: hex(0xF6F4EF), park: hex(0xCDEBBF), plaza: hex(0xFBFAF7), water: hex(0x9FD3F4),
            building: hex(0xEBE8E2), buildingEdge: hex(0xDCD8D0), path: hex(0xE3DED5), rail: hex(0xBDB8B0),
            road: hex(0xFFFFFF), roadEdge: hex(0xDDD8CF), major: hex(0xFFEDB0), majorEdge: hex(0xE6CB82),
            roadText: hex(0x5B5B60), waterText: hex(0x2F79B3), parkText: hex(0x3B7A39), areaText: hex(0x86868B), halo: hex(0xF6F4EF))

        static let dark = Palette(
            ground: hex(0x1F2023), park: hex(0x1F3324), plaza: hex(0x28292D), water: hex(0x173049),
            building: hex(0x2C2D31), buildingEdge: hex(0x36373C), path: hex(0x38393E), rail: hex(0x4E4F55),
            road: hex(0x46474C), roadEdge: hex(0x2A2B2F), major: hex(0x5D5848), majorEdge: hex(0x2E2D2A),
            roadText: hex(0xC9C9CE), waterText: hex(0x76AEDD), parkText: hex(0x86BF84), areaText: hex(0x8E8E93), halo: hex(0x1F2023))

        private static func hex(_ v: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
    }

    /// A road's width on the ground, in meters, and the least it's drawn at, in points on screen.
    private static let widths: [Basemap.Kind: (meters: Double, least: Double)] = [
        .major: (15, 3.2), .street: (11, 2.4), .minor: (8, 1.8), .service: (5, 1.1), .path: (1.5, 0.6), .rail: (1.5, 1),
    ]

    private var areas: [Basemap.Kind: CGPath] = [:]
    private var lines: [Basemap.Kind: CGPath] = [:]
    let bounds: MKMapRect
    private let pointsPerMeter: Double

    init(_ basemap: Basemap) {
        func point(_ c: CLLocationCoordinate2D) -> CGPoint { let p = MKMapPoint(c); return CGPoint(x: p.x, y: p.y) }
        var bounds = MKMapRect.null
        for (kind, shapes) in basemap.areas {
            let path = CGMutablePath()
            for shape in shapes {
                for ring in [shape.outline] + shape.holes { path.addLines(between: ring.map(point)); path.closeSubpath() }
            }
            areas[kind] = path
            let box = path.boundingBox
            bounds = bounds.union(MKMapRect(x: box.minX, y: box.minY, width: box.width, height: box.height))
        }
        for (kind, pieces) in basemap.lines {
            let path = CGMutablePath()
            for piece in pieces { path.addLines(between: piece.map(point)) }
            lines[kind] = path
            let box = path.boundingBox
            bounds = bounds.union(MKMapRect(x: box.minX, y: box.minY, width: box.width, height: box.height))
        }
        self.bounds = bounds
        pointsPerMeter = MKMapPointsPerMeterAtLatitude(bounds.isNull ? 0 : bounds.origin.coordinate.latitude)
    }

    /// Draws in map points. `zoomScale` is screen points per map point, as MapKit gives it.
    func draw(in context: CGContext, zoomScale: CGFloat, palette p: Palette) {
        let point = 1 / zoomScale // one screen point, in map points
        func width(_ kind: Basemap.Kind) -> CGFloat {
            let w = Self.widths[kind]!
            return max(w.meters * pointsPerMeter, w.least * point)
        }
        func fill(_ kind: Basemap.Kind, _ color: CGColor) {
            guard let path = areas[kind] else { return }
            context.addPath(path); context.setFillColor(color); context.fillPath(using: .evenOdd)
        }
        func stroke(_ kind: Basemap.Kind, _ color: CGColor, _ w: CGFloat) {
            guard let path = lines[kind] else { return }
            context.addPath(path); context.setStrokeColor(color); context.setLineWidth(w); context.strokePath()
        }
        context.setLineCap(.round)
        context.setLineJoin(.round)

        fill(.park, p.park)
        fill(.plaza, p.plaza)
        fill(.water, p.water)
        stroke(.path, p.path, width(.path))
        if let buildings = areas[.building] {
            context.addPath(buildings); context.setFillColor(p.building); context.setStrokeColor(p.buildingEdge)
            context.setLineWidth(0.5 * point)
            context.drawPath(using: .eoFillStroke)
        }
        context.saveGState()
        context.setLineDash(phase: 0, lengths: [3 * point, 3 * point])
        stroke(.rail, p.rail, width(.rail))
        context.restoreGState()
        // Every edge first, then every road on top, so roads meet cleanly where they cross.
        let roads: [Basemap.Kind] = [.service, .minor, .street, .major]
        let edge = max(0.8 * point, 1.2 * pointsPerMeter)
        for kind in roads { stroke(kind, kind == .major ? p.majorEdge : p.roadEdge, width(kind) + 2 * edge) }
        for kind in roads { stroke(kind, kind == .major ? p.major : p.road, width(kind)) }
    }

    /// A label as Apple's map sets it: small type with a halo the colour of the ground, so it reads over roads.
    static func label(_ label: Basemap.Label, palette p: Palette, scale: CGFloat) -> (image: CGImage, size: CGSize)? {
        let (size, weight, color): (CGFloat, PlatformFont.Weight, CGColor) = switch label.kind {
        case .road: (label.rank >= 2 ? 12 : 11, .semibold, p.roadText)
        case .water: (12, .medium, p.waterText)
        case .park: (12, .semibold, p.parkText)
        case .area: (12, .bold, p.areaText)
        }
        var font = PlatformFont.systemFont(ofSize: size, weight: weight) as CTFont
        if label.kind == .water { font = CTFontCreateCopyWithSymbolicTraits(font, size, nil, .traitItalic, .traitItalic) ?? font }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: label.name, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
        let haloWidth: CGFloat = 2.5
        let bounds = CTLineGetBoundsWithOptions(line, [])
        let box = CGSize(width: ceil(bounds.width + 2 * haloWidth), height: ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + 2 * haloWidth))
        guard box.width > 0, let context = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let origin = CGPoint(x: haloWidth - bounds.minX, y: haloWidth + CTFontGetDescent(font))
        // The halo: the text's outline, drawn wide and round in the ground's colour.
        context.setTextDrawingMode(.stroke)
        context.setStrokeColor(p.halo)
        context.setLineWidth(haloWidth * 2)
        context.setLineJoin(.round)
        let outline = CTLineCreateWithAttributedString(NSAttributedString(string: label.name, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
        context.textPosition = origin
        CTLineDraw(outline, context)
        context.setTextDrawingMode(.fill)
        context.textPosition = origin
        CTLineDraw(line, context)
        return context.makeImage().map { ($0, box) }
    }
}
