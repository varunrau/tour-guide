import CoreLocation
import SwiftUI

/// A city with a stamp of its own, drawn as one landmark in low light. Anywhere else gets one of its streets.
nonisolated struct City: Identifiable, Sendable {
    let id: String
    let name: LocalizedStringResource
    let latitude: Double, longitude: Double

    static let all: [City] = [
        City(id: "brighton", name: "Brighton", latitude: 50.8225, longitude: -0.1372),
        City(id: "cordoba", name: "Córdoba", latitude: 37.8789, longitude: -4.7794),
        City(id: "granada", name: "Granada", latitude: 37.1761, longitude: -3.5881),
        City(id: "kyoto", name: "Kyoto", latitude: 35.0116, longitude: 135.7681),
        City(id: "london", name: "London", latitude: 51.5074, longitude: -0.1278),
        City(id: "malaga", name: "Málaga", latitude: 36.7202, longitude: -4.4203),
        City(id: "new-york", name: "New York", latitude: 40.7484, longitude: -73.9857),
        City(id: "paris", name: "Paris", latitude: 48.8584, longitude: 2.3400),
        City(id: "rome", name: "Rome", latitude: 41.8902, longitude: 12.4922),
        City(id: "ronda", name: "Ronda", latitude: 36.7407, longitude: -5.1659),
        City(id: "san-francisco", name: "San Francisco", latitude: 37.7749, longitude: -122.4194),
        City(id: "sevilla", name: "Sevilla", latitude: 37.3861, longitude: -5.9926),
    ]

    /// The drawn city that somewhere is in, going by where it is, as its name depends on the language.
    static func at(_ place: CLLocation) -> City? {
        all.map { ($0, CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: place)) }
            .filter { $0.1 < 25_000 }.min { $0.1 < $1.1 }?.0
    }

    func picture(wide: Bool) -> String { "city-\(id)" + (wide ? "-wide" : "") }
}

/// The tours in one city, in the order they were listed.
struct CityTours: Identifiable {
    let place: Place
    let listings: [Listing]
    let city: City?
    var id: String { city?.id ?? place.id }
    var stopCount: Int { listings.reduce(0) { $0 + $1.stopCount } }

    func name(from names: PlaceNames) -> String { city.map { String(localized: $0.name) } ?? names[place] }

    /// Cities in the order of their first tour, then the tours that can't be placed, such as those not on this phone yet.
    static func sort(_ listings: [Listing], tours: (String) -> Tour?) -> (cities: [CityTours], rest: [Listing]) {
        let places = Place.gather(listings.compactMap { tours($0.id) }.sorted { $0.id < $1.id })
        let cities = places.map { place in
            let ids = Set(place.tours.map(\.id))
            return CityTours(place: place, listings: listings.filter { ids.contains($0.id) }, city: City.at(place.center))
        }
        let order = Dictionary(uniqueKeysWithValues: listings.enumerated().map { ($1.id, $0) })
        let placed = Set(cities.flatMap(\.listings).map(\.id))
        return (cities.sorted { order[$0.listings[0].id]! < order[$1.listings[0].id]! }, listings.filter { !placed.contains($0.id) })
    }
}

/// A postage stamp: straight sides with a row of half circles bitten out of each.
nonisolated struct StampShape: Shape {
    var bite = 6.6

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: rect.origin)
            func side(_ length: Double, _ dx: Double, _ dy: Double, from start: CGPoint) {
                var count = max(3, Int((length / bite).rounded()))
                if count.isMultiple(of: 2) { count += 1 } // so it's paper at both corners
                let step = length / Double(count), heading = atan2(dy, dx) * 180 / .pi
                for i in 0..<count {
                    let end = Double(i + 1) * step
                    if i.isMultiple(of: 2) {
                        path.addLine(to: CGPoint(x: start.x + dx * end, y: start.y + dy * end))
                    } else {
                        let middle = end - step / 2
                        path.addArc(center: CGPoint(x: start.x + dx * middle, y: start.y + dy * middle), radius: step / 2,
                                    startAngle: .degrees(heading + 180), endAngle: .degrees(heading), clockwise: true)
                    }
                }
            }
            side(rect.width, 1, 0, from: CGPoint(x: rect.minX, y: rect.minY))
            side(rect.height, 0, 1, from: CGPoint(x: rect.maxX, y: rect.minY))
            side(rect.width, -1, 0, from: CGPoint(x: rect.maxX, y: rect.maxY))
            side(rect.height, 0, -1, from: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// A city as a postage stamp, with its name and how many tours it has. Stamps stay on white paper in dark mode too.
struct CityStamp: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let tours: CityTours
    let name: String
    /// Across the page, for the city nearest you and at the top of its own page.
    var wide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { g in
                if let city = tours.city {
                    Image(city.picture(wide: wide)).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
                } else {
                    TicketArt(tour: tours.place.main, color: tours.place.main.ticket, size: g.size, detail: .small)
                }
            }
            .aspectRatio(wide ? 354 / 184 : 165 / 180, contentMode: .fit)
            let words = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            words {
                Text(name).font(.ticket(wide ? 22 : 16.5, like: wide ? .title2 : .headline)).tracking(wide ? -0.6 : -0.4).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                count.font(.ticket(13, .medium, like: .footnote)).opacity(0.66).minimumScaleFactor(0.8).layoutPriority(1)
            }
            .lineLimit(1)
            .padding(.horizontal, 2)
            .padding(.vertical, wide ? 10 : 9)
        }
        .padding([.horizontal, .top], 8)
        .foregroundStyle(TicketColor.plain.paper.color)
        .background(RGB(hex: "#fffdf8")!.color)
        .clipShape(StampShape())
        .contentShape(.rect)
        .shadow(color: .black.opacity(0.13), radius: 6, y: 3)
        .accessibilityElement(children: .combine)
    }

    private var count: Text {
        let count = String(localized: "\(tours.listings.count) tours")
        return wide ? Text([count, String(localized: "\(tours.stopCount) stops")], format: .list(type: .and, width: .narrow)) : Text(count)
    }
}

extension View {
    /// The middle of a wide screen, so a stamp across it isn't taller than the page.
    func cityColumn() -> some View {
        padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
    }
}

/// Two to a row, three on a wide screen, and one fewer when the words are very large.
struct PairGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder let content: Content
    @State private var width = 0.0

    private var count: Int { (width > 520 ? 3 : 2) - (textSize.isAccessibilitySize ? 1 : 0) }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: count), alignment: .leading, spacing: 12) { content }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    }
}

/// A city's stamp, then its tours.
struct CityPage: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: String
    let listings: [Listing]
    let pictures: Namespace.ID
    let menu: (Listing) -> TicketMenu
    @State private var names = PlaceNames()

    /// A city's place in the navigation path, which otherwise holds tours. No tour's id has a colon.
    static func door(_ id: String) -> String { "city:\(id)" }
    static func id(from door: String) -> String? { door.hasPrefix("city:") ? String(door.dropFirst(5)) : nil }

    var body: some View {
        let tours = CityTours.sort(listings, tours: store.shown).cities.first { $0.id == id }
        ScrollView {
            if let tours {
                VStack(spacing: 20) {
                    CityStamp(tours: tours, name: tours.name(from: names), wide: true)
                    PairGrid { CityTickets(listings: tours.listings, pictures: pictures, menu: menu) }
                    Text(verbatim: Basemap.attribution).font(.caption2).foregroundStyle(.tertiary)
                }
                .cityColumn()
            }
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .navigationTitle(tours?.name(from: names) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: tours == nil) { if tours == nil { dismiss() } } // its last tour was removed
    }
}

/// Tickets for a grid.
struct CityTickets: View {
    let listings: [Listing]
    let pictures: Namespace.ID
    let menu: (Listing) -> TicketMenu

    var body: some View {
        ForEach(listings) { listing in
            NavigationLink(value: listing.id) { SmallTicket(id: listing.id, title: listing.title, listing: listing) }
                .buttonStyle(PressStyle())
                .opens(AllTours.door(listing.id), in: pictures, corner: 18)
                .contextMenu { menu(listing) }
                .shadow(color: .black.opacity(0.1), radius: 6, y: 3)
        }
    }
}
