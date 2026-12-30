import CoreLocation
import SwiftUI

/// A city with a drawing of its own, of one landmark in low light. Anywhere else gets one of its streets.
nonisolated struct City: Identifiable, Sendable {
    let id: String
    let name: LocalizedStringResource
    let latitude: Double, longitude: Double
    /// The colour of its ticket: whichever of the twelve it's drawn in.
    let paper: String
    var ticket: TicketColor { TicketColor.all.first { $0.paper == RGB(hex: paper) } ?? .plain }

    static let all: [City] = [
        City(id: "brighton", name: "Brighton", latitude: 50.8225, longitude: -0.1372, paper: "#ffc2d9"),
        City(id: "cordoba", name: "Córdoba", latitude: 37.8789, longitude: -4.7794, paper: "#db2c18"),
        City(id: "granada", name: "Granada", latitude: 37.1761, longitude: -3.5881, paper: "#f6b9a3"),
        City(id: "kyoto", name: "Kyoto", latitude: 35.0116, longitude: 135.7681, paper: "#efe3cf"),
        City(id: "london", name: "London", latitude: 51.5074, longitude: -0.1278, paper: "#1c3f94"),
        City(id: "malaga", name: "Málaga", latitude: 36.7202, longitude: -4.4203, paper: "#8fdcf0"),
        City(id: "new-york", name: "New York", latitude: 40.7484, longitude: -73.9857, paper: "#ffd23d"),
        City(id: "paris", name: "Paris", latitude: 48.8584, longitude: 2.3400, paper: "#5b2fb8"),
        City(id: "rome", name: "Rome", latitude: 41.8902, longitude: 12.4922, paper: "#f08a24"),
        City(id: "ronda", name: "Ronda", latitude: 36.7407, longitude: -5.1659, paper: "#cfe0a5"),
        City(id: "san-francisco", name: "San Francisco", latitude: 37.7749, longitude: -122.4194, paper: "#8fdcf0"),
        City(id: "sevilla", name: "Sevilla", latitude: 37.3861, longitude: -5.9926, paper: "#f08a24"),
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

/// A city as a ticket like its tours', with its drawing, its name and how many tours it has.
struct CityTicket: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .headline) private var tall = 68
    @ScaledMetric(relativeTo: .title2) private var short = 60
    let tours: CityTours
    let name: String
    /// Across the page, for the city nearest you and at the top of its own page.
    var wide = false

    static func corner(wide: Bool) -> Double { wide ? 24 : 18 }

    var body: some View {
        let color = tours.city?.ticket ?? tours.place.main.ticket, isRow = wide && !textSize.isAccessibilitySize, stub = isRow ? short : tall
        VStack(spacing: 0) {
            GeometryReader { g in
                if let city = tours.city {
                    Image(city.picture(wide: wide)).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
                } else {
                    TicketArt(tour: tours.place.main, color: color, size: g.size, detail: .small)
                }
            }
            .aspectRatio(wide ? 370 / 176 : 181 / 172, contentMode: .fit)
            let words = isRow ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            words {
                Text(name).heading(wide ? 25 : 19, like: wide ? .title2 : .headline).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                count.font(.ticket(14, .medium, like: .subheadline)).minimumScaleFactor(0.8).layoutPriority(1)
            }
            .lineLimit(1)
            .padding(.leading, wide ? 20 : 15).padding(.trailing, wide ? 20 : 12)
            .frame(height: stub)
            .overlay(alignment: .top) { Perforation().foregroundStyle(color.line.color).padding(.horizontal, wide ? 24 : 18).offset(y: -1) }
        }
        .foregroundStyle(color.ink.color)
        .background(color.paper.color)
        .clipShape(TicketShape(corner: CityTicket.corner(wide: wide), notch: wide ? 10 : 8, stub: stub))
        .contentShape(.rect)
        .shadow(color: .black.opacity(0.1), radius: 6, y: 3)
        .accessibilityElement(children: .combine)
    }

    private var count: Text {
        let count = String(localized: "\(tours.listings.count) tours")
        return wide ? Text([count, String(localized: "\(tours.stopCount) stops")], format: .list(type: .and, width: .narrow)) : Text(count)
    }
}

extension View {
    /// The middle of a wide screen, so a ticket across it isn't taller than the page.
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

/// A city's ticket, then its tours.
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
                    CityTicket(tours: tours, name: tours.name(from: names), wide: true)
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
