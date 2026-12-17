import CoreGraphics
import CoreLocation
import Foundation

/// A numbered point on a photo. x and y run from 0 to 1 from the top left; radius is a fraction of the width.
nonisolated struct Annotation: Codable, Hashable, Sendable {
    let x: Double
    let y: Double
    var radius: Double?
    let label: String
    var text: String?
}

nonisolated enum PhotoLayout: String, Sendable { case carousel, feature, grid, stack, compare }

nonisolated struct Media: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case image, audio }
    let id: String
    let kind: Kind
    let mime: String
    let size: Int
    let caption: String
    let credit: String
    let url: URL
    /// Missing from tours downloaded by older versions of the app.
    var annotations: [Annotation]?
    /// The second at which each word of the stop's text is spoken, if this voice note came with that.
    var wordTimes: [Double]?

    var points: [Annotation] { annotations ?? [] }
    var fileName: String {
        let ext = switch mime {
        case "image/jpeg": "jpg"
        case "audio/mpeg": "mp3"
        case "audio/mp4": "m4a"
        default: mime.split(separator: "/").last.map(String.init) ?? "bin"
        }
        return "\(id).\(ext)"
    }
}

/// A web page that a tour's facts come from, with notes that work offline.
nonisolated struct Source: Codable, Hashable, Sendable {
    let title: String
    let url: URL
    var notes: String?
}

/// Advice for the visitor before they set off, such as what to wear.
nonisolated struct Tip: Codable, Hashable, Sendable {
    let title: String
    let text: String
}

/// A place to eat or drink on or near the route.
nonisolated struct Restaurant: Codable, Hashable, Sendable {
    let name: String
    var note: String?
    var lat: Double?
    var lng: Double?
    var url: URL?

    /// Apple Maps at the place, or failing that its website.
    var link: URL? {
        guard let lat, let lng else { return url }
        var maps = URLComponents(string: "https://maps.apple.com/")!
        maps.queryItems = [.init(name: "ll", value: "\(lat),\(lng)"), .init(name: "q", value: name)]
        return maps.url
    }
}

/// A tour inside a stop, as much as is needed to offer it.
nonisolated struct DetailTour: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let stopCount: Int
    let coverMediaId: String?

    var length: String { "\(stopCount) \(stopCount == 1 ? "stop" : "stops")" }
}

nonisolated struct Stop: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let text: String
    let directions: String
    let lat: Double
    let lng: Double
    let media: [Media]
    /// A string, so a layout added later doesn't stop the tour from opening.
    var photoLayout: String?
    /// Another tour that goes into this stop in detail.
    var detailTour: DetailTour?
    /// Missing from tours downloaded by older versions of the app, here and on the tour.
    var sources: [Source]?
    /// Where the stop is on the tour's own map image, from 0 to 1 from the top left.
    var mapX: Double?
    var mapY: Double?

    var layout: PhotoLayout { photoLayout.flatMap(PhotoLayout.init) ?? .carousel }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    var images: [Media] { media.filter { $0.kind == .image } }
    var mapPoint: CGPoint? { if let mapX, let mapY { CGPoint(x: mapX, y: mapY) } else { nil } }
    var voiceNotes: [Media] { media.filter { $0.kind == .audio } }
}

nonisolated struct Tour: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let summary: String
    let place: String
    let author: String?
    let revision: Int
    let updatedAt: Double
    var isOwner: Bool
    var anyoneCanEdit: Bool
    let shareUrl: URL
    let coverMediaId: String?
    /// "#RRGGBB", chosen by whoever made the tour.
    var accentColor: String?
    /// The tour's own map, such as a floor plan, shown instead of the street map.
    var mapMediaId: String?
    var sources: [Source]?
    /// Missing from tours downloaded by older versions of the app.
    var tips: [Tip]?
    var restaurants: [Restaurant]?
    let media: [Media]
    let stops: [Stop]

    var allMedia: [Media] { media + stops.flatMap(\.media) }
    /// Tours this one opens from its stops, each listed once.
    var detailIDs: [String] { stops.compactMap(\.detailTour?.id).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    /// True when every stop is in the same place, as in a tour of one painting, so a map would say nothing.
    var isInOnePlace: Bool {
        guard let first = stops.first else { return true }
        let here = CLLocation(latitude: first.lat, longitude: first.lng)
        return stops.count > 1 && stops.allSatisfy { here.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lng)) < 10 }
    }
    var cover: Media? { allMedia.first { $0.id == coverMediaId } }
    var mapImage: Media? { media.first { $0.id == mapMediaId && $0.kind == .image } }
    /// The introduction's photos, without the cover or the map.
    var photos: [Media] { media.filter { $0.kind == .image && $0.id != coverMediaId && $0.id != mapMediaId } }
    /// "Seville" from "Seville, Spain", for headings such as the weather's.
    var placeName: String { place.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 } ?? title }
    var downloadSize: Int { allMedia.reduce(0) { $0 + $1.size } }
    var listing: Listing {
        Listing(id: id, title: title, place: place, author: author, revision: revision, isOwner: isOwner,
                shareUrl: shareUrl, stopCount: stops.count, coverMediaId: coverMediaId)
    }
}

/// A tour as it appears in the library.
nonisolated struct Listing: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let place: String
    let author: String?
    let revision: Int
    var isOwner: Bool
    let shareUrl: URL
    let stopCount: Int
    let coverMediaId: String?
    /// Tours of yours that open this one from a stop.
    var partOf: [String]?
}

nonisolated extension JSONDecoder {
    static var api: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }
}

nonisolated extension JSONEncoder {
    static var api: JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }
}

nonisolated extension String {
    /// Markdown as plain words, for reading aloud.
    var spoken: String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: self, options: options)).map { String($0.characters) } ?? self
    }
}

/// Finds the tour id in a share link or the app's own link.
func tourID(from url: URL) -> String? {
    let parts: [String] = switch url.scheme?.lowercased() {
    case "tourguide": [url.host() ?? ""] + url.pathComponents.filter { $0 != "/" }
    case "https" where url.host()?.lowercased() == API.host: url.pathComponents.filter { $0 != "/" }
    default: []
    }
    guard parts.count == 2, parts[0] == "t", !parts[1].isEmpty, parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
    return parts[1]
}
