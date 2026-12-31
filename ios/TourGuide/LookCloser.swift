import SwiftUI

/// Another tour that goes into a stop in detail is offered there as extras: an optional detour that stays part
/// of the tour being taken, with its colours, no page of its own, and no second Start button.
struct Closer: Hashable {
    /// The tour the extras come from.
    let tour: String
    /// The extra that was picked, or nil to begin where they were left.
    let start: String?
    /// What was tapped to open them.
    let door: String
    /// The stop, or the extra, they were opened from.
    let number: Int
    let isExtra: Bool
    /// The stop to go on to afterwards.
    let next: Int?

    /// The door of the player's button.
    static let button = "button"

    var back: Text { isExtra ? Text("Extra \(number)") : Text("Stop \(number)") }
    var backLabel: Text { isExtra ? Text("Back to Extra \(number)") : Text("Back to Stop \(number)") }
}

extension Stop {
    /// The tour that goes into this stop in detail, if it has anything in it.
    var extras: DetailTour? { detailTour.flatMap { $0.stopCount > 0 ? $0 : nil } }
}

extension Store {
    /// A tour inside another, in the language the outer one is shown in if it comes in that.
    func extras(_ id: String, in outer: Tour) -> Tour? {
        guard let tour = tours[id] else { return nil }
        return tour.translated(to: tour.language(matching: tours[outer.id].flatMap { language(for: $0) ?? $0.language }, or: language(for: tour)))
    }
}

extension Tour {
    /// Which of the tour's languages to show beside something in another: the same one if it comes in that. Nil is its own.
    func language(matching wanted: String?, or other: String?) -> String? {
        guard let wanted, let match = languages.first(where: { ($0 ?? language) == wanted }) else { return other }
        return match
    }
}

extension Text {
    /// A button in the player: a tint of its colour, or solid when it's the way on.
    func playerAction(_ color: TicketColor, isMain: Bool = false) -> some View {
        font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(isMain ? color.paper.color : color.ink.color)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(color.ink.color.opacity(isMain ? 1 : 0.13), in: .capsule)
            .contentShape(.capsule)
    }
}

/// Fetches the extras if they aren't on this phone yet, then opens straight on one.
struct ExtrasScreen: View {
    @Environment(Store.self) private var store
    let closer: Closer
    let outer: Tour
    @Binding var path: [Closer]
    @Binding var carriesOn: Bool
    let pictures: Namespace.ID
    @State private var failure: String?

    var body: some View {
        Group {
            if let tour = store.extras(closer.tour, in: outer), let first = closer.start ?? resume(tour) {
                StopWalk(tour: tour, outer: outer, closer: closer, startingAt: first, path: $path, carriesOn: $carriesOn, pictures: pictures)
            } else if let failure {
                ContentUnavailableView {
                    Label("Couldn’t open these extras", systemImage: "exclamationmark.triangle")
                } description: { Text(failure).note() } actions: { Button("Try Again") { Task { await load() } } }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Color.paper, ignoresSafeAreaEdges: .all)
        .task { await load() }
    }

    private func resume(_ tour: Tour) -> String? {
        let i = store.progress(in: tour.id).stop
        return tour.stops.indices.contains(i) ? tour.stops[i].id : nil
    }

    private func load() async {
        failure = nil
        defer { Task { await store.narrate(closer.tour) } }
        do { try await store.load(closer.tour, fromStop: true) } catch is CancellationError {} catch { failure = error.localizedDescription }
    }
}

/// The extras' own map, where picking one goes to it.
struct ExtrasMap: View {
    @Environment(Store.self) private var store
    let tour: Tour
    let color: TicketColor
    let pick: (String) -> Void
    @State private var basemap: Basemap?

    var body: some View {
        MapScreen(tour: tour, basemap: basemap, color: color, pick: pick)
            .task { basemap = store.downloaded[tour.id] == nil ? nil : await store.basemap(tour.id) }
    }
}

/// At the end of a stop's page: what the extras are, and each of them to pick from.
struct ExtrasList: View {
    @Environment(Store.self) private var store
    let detail: DetailTour
    let outer: Tour
    let door: String
    let pictures: Namespace.ID
    let open: (String?) -> Void
    @State private var showsAll = false

    /// A long list, as in a museum, starts short.
    private static let few = 4

    var body: some View {
        let tour = store.extras(detail.id, in: outer), stops = tour?.stops ?? []
        let shown = showsAll || stops.count <= Self.few + 1 ? stops : Array(stops.prefix(Self.few))
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tour?.title ?? detail.title).heading(.section).accessibilityAddTraits(.isHeader)
                Text("\(detail.stopCount) extras").font(.subheadline).foregroundStyle(Color.soft)
            }
            if let tour, !tour.summary.isEmpty { Prose(text: tour.summary) }
            if let tips = tour?.tips, !tips.isEmpty { TipsRow(tips: tips) }
            VStack(spacing: 0) {
                ForEach(shown) { stop in
                    row(stop.title, image: stop.images.first, isLocked: stop.locked == true) { open(stop.id) }
                        .opens(stop.id, in: pictures, corner: .inCard)
                    if stop.id != stops.last?.id { Divider().padding(.leading, 16) }
                }
                if stops.isEmpty {
                    // Not on this phone yet.
                    row(String(localized: "Look closer"), image: nil, isLocked: false) { open(nil) }.opens(door, in: pictures, corner: .inCard)
                } else if shown.count < stops.count {
                    Button { withAnimation { showsAll = true } } label: {
                        Text("Show all \(stops.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                            .frame(maxWidth: .infinity, minHeight: 52).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Color.panel, in: .rect(cornerRadius: .card))
            if let tour, !tour.photos.isEmpty { PhotoGallery(photos: tour.photos, subject: tour.title, tourID: tour.id) }
        }
        .padding(.top, 20)
        .task { if store.tours[detail.id] == nil { try? await store.load(detail.id, fromStop: true) } }
    }

    private func row(_ title: String, image: Media?, isLocked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let image {
                    MediaImage(url: store.url(for: image, in: detail.id), maxPixels: 180)
                        .frame(width: 52, height: 52).clipShape(.rect(cornerRadius: .inCard))
                }
                Text(title).font(.headline).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isLocked ? "lock.fill" : "chevron.forward").font(.footnote.bold()).foregroundStyle(Color.soft).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}
