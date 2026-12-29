import CoreLocation
import SwiftUI

/// The tours as a row of tickets to swipe through, on a page tinted with the one in front, over a strip of small ones to jump along.
struct TicketRow: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let listings: [Listing]
    let distances: [String: Double]
    let agents: [Agent]
    /// Whether to offer connecting an agent on the last ticket, once it's known that none is.
    let needsAgent: Bool
    let ideas: [Idea]
    let pictures: Namespace.ID
    let menu: (Listing) -> TicketMenu
    let connect: () -> Void
    let ask: (Agent) -> Void
    let showAll: () -> Void
    @Binding var current: String?

    /// The last ticket, for a tour that hasn't been made yet.
    static let next = "next"
    private var ids: [String] { listings.map(\.id) + [TicketRow.next] }
    private var front: String { current.flatMap { ids.contains($0) ? $0 : nil } ?? ids[0] }

    private func color(_ id: String) -> TicketColor { id == TicketRow.next ? .plain : .of(id, accent: store.tours[id]?.accentColor) }

    var body: some View {
        GeometryReader { g in
            let size = ticketSize(in: g.size)
            VStack(spacing: 0) {
                Spacer(minLength: 8)
                tickets(size, margin: max(0, (g.size.width - size.width) / 2))
                    .frame(height: size.height)
                Spacer(minLength: 14)
                if !listings.isEmpty {
                    TicketStrip(ids: ids, front: front, color: color) { id in withAnimation(reduceMotion ? nil : .snappy) { current = id } }
                        .frame(height: 64)
                    Button(action: showAll) {
                        HStack(spacing: 5) {
                            if distances.isEmpty { Text("\(listings.count) tours") } else { Text("\(listings.count) tours, nearest first") }
                            Image(systemName: "chevron.forward").imageScale(.small).fontWeight(.bold)
                        }
                        .font(.ticket(15, .semibold, like: .subheadline))
                        .foregroundStyle(front == TicketRow.next ? Color.ink : color(front).pageInk)
                        .frame(minWidth: 120, minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("All tours")
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .background { (front == TicketRow.next ? Color.paper : color(front).page).ignoresSafeArea().animation(.smooth(duration: 0.45), value: front) }
        .sensoryFeedback(.selection, trigger: front)
    }

    /// As tall as there's room for, in a ticket's proportions, with the next one peeking in at the side.
    private func ticketSize(in room: CGSize) -> CGSize {
        let width = min(room.width - 80, 390)
        return CGSize(width: max(200, width), height: max(240, min(room.height - (listings.isEmpty ? 40 : 134), width * 588 / 322)))
    }

    private func tickets(_ size: CGSize, margin: Double) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 14) {
                ForEach(listings) { listing in
                    NavigationLink(value: listing.id) {
                        BigTicket(listing: listing, size: size, distance: distances[listing.id].map(TicketRow.away))
                    }
                    .buttonStyle(PressStyle())
                    .overlay(alignment: .bottomTrailing) { PlayDisc(id: listing.id) }
                    .opens(listing.id, in: pictures, corner: 24)
                    .contextMenu { menu(listing) }
                    .shadow(color: .black.opacity(0.13), radius: 14, y: 9)
                    .id(listing.id)
                }
                NextTicket(size: size, isFirst: listings.isEmpty, agents: agents, needsAgent: needsAgent, ideas: ideas, connect: connect, ask: ask)
                    .shadow(color: .black.opacity(0.13), radius: 14, y: 9)
                    .id(TicketRow.next)
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $current, anchor: .center)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, margin, for: .scrollContent)
        .scrollClipDisabled()
    }

    /// "5 min walk" when it's near enough, or else how far.
    static func away(_ meters: Double) -> String {
        if meters < 3000 {
            let minutes = max(1, (meters * 1.25 / 80).rounded()) // streets are longer than a straight line
            return String(localized: "\(Duration.seconds(minutes * 60).formatted(.units(allowed: [.minutes], width: .abbreviated))) walk")
        }
        let distance = Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .wide, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...(meters < 16_000 ? 1 : 0)))))
        return String(localized: "\(distance) away")
    }
}

/// Every ticket in miniature: tap one, or slide along them.
private struct TicketStrip: View {
    let ids: [String]
    let front: String
    let color: (String) -> TicketColor
    let pick: (String) -> Void

    var body: some View {
        GeometryReader { g in
            let width = Double(ids.count) * 30 + 8
            if width + 32 <= g.size.width {
                row.frame(maxWidth: .infinity)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 6).onChanged { slide(to: $0.location.x - (g.size.width - width) / 2) })
            } else {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) { row.padding(.horizontal, 16) }
                        .scrollIndicators(.hidden)
                        .onChange(of: front, initial: true) { withAnimation(.snappy) { reader.scrollTo(front, anchor: .center) } }
                }
            }
        }
        // The tickets themselves can be swiped and read.
        .accessibilityHidden(true)
    }

    private func slide(to x: Double) {
        let id = ids[min(max(Int(x / 30), 0), ids.count - 1)]
        if id != front { pick(id) }
    }

    private var row: some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(ids, id: \.self) { id in
                MiniTicket(id: id, color: color(id), isFront: id == front)
                    .onTapGesture { pick(id) }
            }
        }
        .frame(height: 64)
        .animation(.snappy, value: front)
    }
}

private struct MiniTicket: View {
    @Environment(Store.self) private var store
    let id: String
    let color: TicketColor
    let isFront: Bool

    var body: some View {
        // Drawn at the larger size and scaled, so it doesn't need drawing twice.
        let scale = isFront ? 1 : 25.0 / 38
        VStack(spacing: 0) {
            if id == TicketRow.next {
                Color.ink.overlay { Image(systemName: "plus").font(.system(size: 17, weight: .heavy)).foregroundStyle(Color.paper) }
            } else {
                TicketArt(tour: store.tours[id], color: color, size: CGSize(width: 38, height: 46), detail: .tiny)
                color.paper.color
            }
        }
        .frame(width: 38, height: 64)
        .clipShape(TicketShape(corner: 6, notch: 3, stub: 18))
        .scaleEffect(scale)
        .frame(width: 38 * scale, height: 64 * scale)
        .contentShape(.rect)
    }
}

/// Printed in reverse: the tour you don't have yet, and how to get it.
private struct NextTicket: View {
    @Environment(Store.self) private var store
    let size: CGSize
    /// The only ticket there is.
    let isFirst: Bool
    let agents: [Agent]
    let needsAgent: Bool
    let ideas: [Idea]
    let connect: () -> Void
    let ask: (Agent) -> Void
    @State private var copied: Idea?
    @State private var top = 0.0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if ideas.isEmpty || isFirst { AgentStrip(grid: .paper).background(Color.ink) } else { places }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            VStack(alignment: .leading, spacing: 10) {
                Text(isFirst ? "No tours yet" : needsAgent ? "Connect agents with Tour Guide" : "Your next tour")
                    .font(.ticket(27)).tracking(-0.8).lineLimit(2).minimumScaleFactor(0.7)
                Text(isFirst ? "Ask your AI agent to make a tour of anywhere, or open a link someone shared with you."
                     : "Agents can research a place, write the tour with photos and a map, and translate it, straight into your library.")
                    .font(.subheadline).opacity(0.8).lineLimit(5).minimumScaleFactor(0.8)
                VStack(spacing: 8) {
                    if let agent = agents.first {
                        Button("Ask \(agent.called) for a Tour") { ask(agent) }.buttonStyle(TicketButtonStyle(fill: .paper, label: .ink))
                    } else {
                        Button("Connect an Agent", action: connect).buttonStyle(TicketButtonStyle(fill: .paper, label: .ink))
                    }
                    if isFirst {
                        Button { store.path = [API.sampleTourID] } label: {
                            Text("Try a Sample Tour").font(.ticket(17, .semibold, like: .headline))
                                .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                        }
                    }
                }
                .padding(.top, 6)
            }
            .buttonStyle(.plain)
            .padding(EdgeInsets(top: 20, leading: 24, bottom: isFirst ? 12 : 22, trailing: 24))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .top) { Perforation().padding(.horizontal, 24).offset(y: -1) }
            .onGeometryChange(for: Double.self) { $0.size.height } action: { top = $0 }
        }
        .foregroundStyle(Color.paper)
        .frame(width: size.width, height: size.height)
        .background(Color.ink)
        .clipShape(TicketShape(stub: top))
        .sensoryFeedback(.success, trigger: copied)
    }

    /// What's nearby without a tour, to ask for.
    private var places: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Places near you without a tour yet. Tap one to copy a request for your AI agent.").font(.subheadline).opacity(0.8)
            FlowLayout(spacing: 8) {
                ForEach(ideas) { idea in
                    Button {
                        UIPasteboard.general.string = idea.prompt
                        withAnimation { copied = idea }
                    } label: {
                        Label(idea.name, systemImage: copied == idea ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .overlay { Capsule().strokeBorder(Color.paper.opacity(0.35), lineWidth: 1.5) }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityHint("Copies a request for your AI agent")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
    }
}

/// What a long press on a ticket offers.
struct TicketMenu: View {
    let listing: Listing
    let delete: () -> Void
    let remove: () -> Void

    var body: some View {
        ShareLink(item: listing.shareUrl)
        if listing.isOwner {
            Button("Delete Tour", systemImage: "trash", role: .destructive, action: delete)
        } else {
            Button("Remove from Library", systemImage: "minus.circle", role: .destructive, action: remove)
        }
    }
}

/// Every tour at once, gathered by place when there's more than one, then the tours inside those you've started.
struct AllTours: View {
    @Environment(Store.self) private var store
    let listings: [Listing]
    let pictures: Namespace.ID
    let menu: (Listing) -> TicketMenu
    @State private var names = PlaceNames()

    /// Tickets opened from here grow out of here, not out of the row underneath.
    static func door(_ id: String) -> String { "all-\(id)" }

    private struct Group: Identifiable { let id: String; let name: String?; let listings: [Listing] }

    private var places: [Place] {
        Place.gather(listings.compactMap { store.shown($0.id) }.sorted { $0.id < $1.id }).filter { $0.tours.count > 1 }
    }

    /// Places with several tours by name, then the rest together.
    private func groups(_ places: [Place]) -> [Group] {
        let gathered = places.map { place in
            let ids = Set(place.tours.map(\.id))
            return Group(id: place.id, name: names[place], listings: listings.filter { ids.contains($0.id) })
        }
        let seen = Set(gathered.flatMap(\.listings).map(\.id)), rest = listings.filter { !seen.contains($0.id) }
        if gathered.isEmpty || (gathered.count == 1 && rest.isEmpty) { return [Group(id: "all", name: nil, listings: listings)] }
        return gathered + (rest.isEmpty ? [] : [Group(id: "rest", name: String(localized: "Elsewhere"), listings: rest)])
    }

    /// Tours that open from the stops of tours you've started, and that you haven't started yourself.
    private var deeper: [(detail: DetailTour, from: Tour, stop: Int)] {
        var found: [(DetailTour, Tour, Int)] = [], seen = Set(listings.map(\.id))
        for (id, _) in store.leftOff.sorted(by: { $0.value.at > $1.value.at }) {
            guard let tour = store.shown(id) else { continue }
            for (i, stop) in tour.stops.enumerated() {
                guard let detail = stop.detailTour, store.leftOff[detail.id] == nil, seen.insert(detail.id).inserted else { continue }
                found.append((detail, tour, i + 1))
            }
        }
        return Array(found.prefix(6))
    }

    var body: some View {
        let places = places, deeper = deeper
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                ForEach(groups(places)) { group in
                    VStack(alignment: .leading, spacing: 12) {
                        if let name = group.name { Text(name).font(.ticket(24, like: .title2)).tracking(-0.6).accessibilityAddTraits(.isHeader) }
                        grid {
                            ForEach(group.listings) { listing in
                                NavigationLink(value: listing.id) { SmallTicket(id: listing.id, title: listing.title, listing: listing) }
                                    .buttonStyle(PressStyle())
                                    .opens(AllTours.door(listing.id), in: pictures, corner: 13)
                                    .contextMenu { menu(listing) }
                            }
                        }
                    }
                }
                if !deeper.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Go deeper").font(.ticket(24, like: .title2)).tracking(-0.6).accessibilityAddTraits(.isHeader)
                            Text("Tours that open from the stops of tours you’ve started").font(.subheadline).foregroundStyle(.secondary)
                        }
                        grid {
                            ForEach(deeper, id: \.detail.id) { item in
                                NavigationLink(value: item.detail.id) {
                                    SmallTicket(id: item.detail.id, title: item.detail.title, listing: nil, note: String(localized: "\(item.detail.stopCount) stops"))
                                }
                                .buttonStyle(PressStyle())
                                .opens(AllTours.door(item.detail.id), in: pictures, corner: 13)
                                .accessibilityHint("From \(item.from.title), stop \(item.stop)")
                            }
                        }
                    }
                }
                Text(verbatim: Basemap.attribution).font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8).padding(.bottom, 24)
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .navigationTitle("All tours")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { try? await store.refresh() }
        .task(id: places.map(\.id)) { await names.find(places) }
    }

    private func grid(@ViewBuilder _ tickets: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 106, maximum: 170), spacing: 8, alignment: .top)], alignment: .leading, spacing: 10, content: tickets)
            .shadow(color: .black.opacity(0.1), radius: 6, y: 3)
    }
}
