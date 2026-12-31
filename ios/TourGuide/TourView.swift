import SwiftUI

struct TourView: View {
    @Environment(Store.self) private var store
    let id: String
    /// Opened from a stop of another tour, rather than from the library or a link.
    var fromStop = false
    /// Set when it's shown as one of another tour's stops: opens a tour inside one of its own stops there.
    var inPager: ((DetailTour) -> Void)? = nil
    @State private var failure: String?
    @State private var settingFailure: String?
    @State private var basemap: Basemap?
    @State private var showMap = false
    /// How tall the words on the ticket are.
    @State private var stub = 0.0
    @State private var playing: StopSelection?
    /// The tour inside a stop, which opens in place of the stop itself.
    @State private var inside: String?

    /// The stop whose picture the open one closes to.
    @State private var door = ""
    @Namespace private var pictures
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var textSize

    struct StopSelection: Identifiable, Hashable { let id: String }

    var body: some View {
        Group {
            if let tour = store.tours[id] {
                let language = store.language(for: tour)
                // A tour that comes in several languages has its buttons and labels in the one it's shown in.
                content(tour.translated(to: language))
                    .environment(\.locale, tour.languages.count > 1 ? (language ?? tour.language).flatMap(Locale.app) ?? locale : locale)
            } else if let failure {
                ContentUnavailableView {
                    Label("Couldn’t open this tour", systemImage: "exclamationmark.triangle")
                } description: { Text(failure).note() } actions: { Button("Try Again") { Task { await load() } } }
            } else if let preview = store.preview(of: id) { GeometryReader { opening(preview, in: $0) } } else { ProgressView() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: id) { await load() }
        .task(id: store.tours[id]?.stops.first) {
            // Ready for Start Tour, so the first stop doesn't open with gaps.
            for photo in store.tours[id]?.stops.first?.images.prefix(4) ?? [] { _ = await MediaImage.load(store.url(for: photo, in: id), maxPixels: 1400) }
        }
        .onChange(of: store.tours[id] != nil && store.openingStop?.tour == id, initial: true) { _, ready in
            // Opened from a link to one of its stops.
            guard ready, let stop = store.openingStop?.stop else { return }
            store.openingStop = nil
            if store.tours[id]?.stops.contains(where: { $0.id == stop }) == true { door = stop; playing = .init(id: stop) }
        }
        .task(id: store.downloaded[id]) { basemap = store.downloaded[id] == nil ? nil : await store.basemap(id) }
    }

    private func load() async {
        failure = nil
        defer { Task { await store.narrate(id) } } // picks up where an interrupted recording left off
        do { try await store.load(id, fromStop: fromStop) } catch is CancellationError {} catch { failure = error.localizedDescription }
    }

    /// The ticket's place on the page: as wide as the words below it, and on its side where there's room.
    private struct Card {
        let width, height: Double
        let lying: Bool

        init(in page: CGSize, text: DynamicTypeSize) {
            width = max(1, min(page.width - 40, 720))
            lying = page.width >= 600 && !text.isAccessibilitySize // very large words don't fit beside the map
            height = lying ? min(300, max(200, page.height * 0.55)) : min(width * 1.12, max(300, page.height * 0.68))
        }

        /// The width of the words when it's on its side.
        var side: Double { width * 0.42 }
        /// The map's height above the words, which take what they need below it.
        var art: Double { height - 100 }
    }

    /// The ticket alone, for a tour that's still being fetched.
    private func opening(_ preview: Store.Preview, in page: GeometryProxy) -> some View {
        let color = TicketColor.of(id, accent: nil), card = Card(in: page.size, text: textSize)
        return VStack(spacing: 0) {
            Text(preview.title).heading(.page)
                .foregroundStyle(color.ink.color)
                // Where it stays once the rest arrives.
                .padding(EdgeInsets(top: card.lying ? 24 : card.art + 20, leading: 22, bottom: 22, trailing: 22))
                .frame(width: card.lying ? card.side : card.width, alignment: .leading)
                .frame(width: card.width, alignment: .trailing)
                .frame(minHeight: card.height, alignment: .top)
                .background(color.paper.color, in: .rect(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.1), radius: 14, y: 6)
                .padding(.top, 8)
            ProgressView().padding(40)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Color.paper, ignoresSafeAreaEdges: .all)
    }

    /// The top of the page is the tour's ticket: its streets, then its name past the tear.
    private func ticket(_ tour: Tour, in page: GeometryProxy) -> some View {
        let color = tour.ticket, card = Card(in: page.size, text: textSize), lying = card.lying
        let height = lying ? max(card.height, stub) : card.art + stub, end = lying ? card.side : stub
        let words = heading(tour)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: lying ? 24 : 20, leading: 22, bottom: 22, trailing: 22))
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { stub = $0 }
        return Group {
            if lying {
                HStack(alignment: .top, spacing: 0) {
                    streets(tour, size: CGSize(width: card.width - end, height: height))
                    words.frame(width: end)
                }
                .overlay(alignment: .trailing) { Perforation(down: true, dot: 2.5).foregroundStyle(color.line.color).padding(.vertical, 24).padding(.trailing, end - 1.25) }
            } else {
                VStack(spacing: 0) {
                    streets(tour, size: CGSize(width: card.width, height: card.art))
                    words
                }
                .overlay(alignment: .bottom) { Perforation(dot: 2.5).foregroundStyle(color.line.color).padding(.horizontal, 24).padding(.bottom, max(0, stub - 1.25)) }
            }
        }
        .frame(width: card.width, height: lying ? height : nil, alignment: .top)
        .foregroundStyle(color.ink.color)
        .background(color.paper.color)
        .clipShape(TicketShape(corner: 24, notch: 12, stub: end, lying: lying))
        .shadow(color: .black.opacity(0.1), radius: 14, y: 6)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    /// The ticket's picture, which opens the map if the tour has streets to show.
    @ViewBuilder private func streets(_ tour: Tour, size: CGSize) -> some View {
        let color = tour.ticket, picture = TicketArt(tour: tour, color: color, progress: store.progress(in: id), size: size)
        if tour.mapImage == nil, !tour.isInOnePlace, !tour.stops.isEmpty {
            Button { showMap = true } label: {
                picture.overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline.bold())
                        .foregroundStyle(color.paper.color)
                        .frame(width: 40, height: 40).background(color.ink.color, in: .circle).padding(14)
                }
                .contentShape(.rect)
                .opens("map", in: pictures, corner: 0)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open map")
        } else { picture }
    }

    /// The whole page scrolls as one, on any screen: the ticket, then the words in a readable column.
    private func scroll(_ tour: Tour, in page: GeometryProxy) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 24) {
                    ticket(tour, in: page)
                    VStack(alignment: .leading, spacing: 26) {
                        actions()
                        if let tips = tour.tips, !tips.isEmpty { TipsRow(tips: tips) }
                        // The stops come before anything longer, so they're in view as soon as the page opens.
                        if !tour.stops.isEmpty {
                            if let plan = tour.mapImage { map(tour, plan: plan) }
                            stops(tour)
                        }
                        if let cover = tour.cover {
                            MediaImage(url: store.url(for: cover, in: id), shape: .ratio(16 / 10))
                                .clipShape(.rect(cornerRadius: 22))
                        }
                        if !tour.summary.isEmpty { Prose(text: tour.summary) }
                        if !tour.photos.isEmpty { PhotoGallery(photos: tour.photos, subject: tour.title, tourID: id) }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 40)
            }
            .safeAreaInset(edge: .bottom) {
                Group {
                    if tour.locked == true {
                        VStack(spacing: 6) {
                            BuyTourButton(tour: tour, color: tour.ticket)
                            Button("Try the First Stop") { start(tour) }.font(.subheadline.weight(.semibold)).padding(.vertical, 4)
                        }
                        // Three buttons in a row are too much to float over the text, so they get a stub of their own.
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16).padding(.horizontal, 20).padding(.bottom, 8)
                        .background(Color.paper, ignoresSafeAreaEdges: [.bottom, .horizontal])
                        .overlay(alignment: .top) { Perforation(dot: 2.5).foregroundStyle(Color.ink.opacity(0.45)).padding(.horizontal, 20) }
                    } else { startButton(tour).padding(.horizontal, 20).padding(.bottom, 8) }
                }
            }
            // Keeps the stop that's open in view underneath, so it closes to somewhere you can see.
            .onChange(of: door) { if playing != nil { reader.scrollTo(door, anchor: .center) } }
        }
        .background(Color.paper, ignoresSafeAreaEdges: .all)
    }

    private func content(_ tour: Tour) -> some View {
        // Measured from outside, as a scroll view grows to fit anything too wide inside it, and would never shrink back.
        GeometryReader { scroll(tour, in: $0) }
        .tint(Color(tour.accent)) // not the toolbar
        .toolbar {
            // In another tour's pager, whose own buttons are at the top.
            if inPager == nil {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    saving
                    ShareLink(item: tour.shareUrl, subject: Text(tour.title))
                    settings(tour)
                }
            }
        }
        .failureAlert("Couldn’t change that setting", message: $settingFailure)
        .fullScreenCover(isPresented: $showMap) {
            MapScreen(tour: tour, basemap: basemap)
                .navigationTransition(.zoom(sourceID: "map", in: pictures))
                .interactiveDismissDisabled() // dragging moves the map
        }
        .navigationDestination(item: $inside) { TourView(id: $0, fromStop: true).navigationTransition(.zoom(sourceID: door, in: pictures)) }
        .fullScreenCover(item: $playing) { playing in
            StopPager(tour: tour, startingAt: playing.id) { door = $0 }
                .navigationTransition(.zoom(sourceID: door, in: pictures))
        }
    }

    private func heading(_ tour: Tour) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tour.title).heading(.page).accessibilityAddTraits(.isHeader)
            byline(tour).font(.subheadline).opacity(0.9)
            if tour.preview == true {
                Label("Private preview, until the place accepts it", systemImage: "lock.fill").font(.subheadline).opacity(0.9)
            }
        }
    }

    /// Where the tour is and who made it.
    private func byline(_ tour: Tour) -> Text {
        switch (tour.place.isEmpty ? nil : tour.place, tour.author) {
        case let (place?, author?): Text("\(place) · by \(author)")
        case let (place?, nil): Text(place)
        case let (nil, author?): Text("by \(author)")
        case (nil, nil): Text(verbatim: "")
        }
    }

    @ViewBuilder private func actions() -> some View {
        if store.downloads[id] == nil, let progress = store.narrating[id] {
            Label { Text("Recording the narration, \(progress.done + 1) of \(progress.total). Keep the app open.") } icon: { ProgressView() }
                .note().foregroundStyle(Color.soft)
        }
    }

    /// Everything about the tour that you'd rarely change, in one menu.
    @ViewBuilder private func settings(_ tour: Tour) -> some View {
        let original = store.tours[id].flatMap { $0.languages.count > 1 ? $0 : nil }, isMine = tour.isOwner && store.isSignedIn
        let isSaved = store.downloaded[id] != nil && store.downloads[id] == nil, saving = store.downloads[id]
        // There while the tour is still being saved, so Share doesn't move when it's done.
        if original != nil || isMine || isSaved || saving != nil {
            Menu("Tour settings", systemImage: "ellipsis") {
                if let original {
                    Picker("Language", systemImage: "globe", selection: Binding { store.language(for: original) } set: { code in withAnimation { store.choose(code, for: id) } }) {
                        ForEach(original.languages, id: \.self) { code in
                            Group { if let name = (code ?? original.language).map(languageName) { Text(name) } else { Text("Original") } }.tag(code)
                        }
                    }
                    .pickerStyle(.menu)
                }
                if isMine {
                    Toggle("Anyone can edit", systemImage: "person.2", isOn: Binding { tour.anyoneCanEdit } set: { on in
                        Task { do { try await store.setAnyoneCanEdit(id, on) } catch { settingFailure = error.localizedDescription } }
                    })
                }
                Section {
                    if isSaved { Label("Available offline", systemImage: "arrow.down.circle.fill") } else if let saving {
                        Label("Saving for offline, \(saving.formatted(.percent.precision(.fractionLength(0))))", systemImage: "arrow.down.circle")
                    }
                }
            }
        }
    }

    /// In the navigation bar while the tour is being saved on this phone: how far along it is.
    @ViewBuilder private var saving: some View {
        if let progress = store.downloads[id] {
            let percent = progress.formatted(.percent.precision(.fractionLength(0)))
            Menu {
                if store.downloaded[id] == nil { Text("Saving for offline, \(percent)") } else { Text("Updating, \(percent)") }
            } label: {
                ZStack {
                    Circle().stroke(.secondary.opacity(0.4), lineWidth: 2.5)
                    Circle().trim(from: 0, to: max(0.03, progress))
                        .stroke(.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear, value: progress)
                    Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
                }
                .frame(width: 20, height: 20)
                .accessibilityElement()
                .accessibilityLabel(store.downloaded[id] == nil ? "Saving for offline, \(percent)" : "Updating, \(percent)")
            }
        }
    }

    /// A stop with a tour inside opens that tour's page, rather than its own.
    private func open(_ stop: Stop) {
        door = stop.id
        if let detail = stop.detailTour, stop.locked != true {
            store.heard(stop.id, in: id)
            if let inPager { inPager(detail) } else { inside = detail.id }
        } else { playing = .init(id: stop.id) }
    }

    private func start(_ tour: Tour) {
        if let first = tour.stops.first { door = first.id; playing = .init(id: first.id) }
    }

    private func startButton(_ tour: Tour) -> some View {
        Button { start(tour) } label: {
            Label("Start Tour", systemImage: "play.fill")
        }
        .buttonStyle(TicketButtonStyle(tour.ticket))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
        .disabled(tour.stops.isEmpty)
    }

    /// The tour's own map, such as a floor plan.
    private func map(_ tour: Tour, plan: Media) -> some View {
        Button { showMap = true } label: {
            MediaImage(url: store.url(for: plan, in: id), shape: .natural)
                .overlay { PlanPins(stops: tour.stops, color: tour.ticket, selection: nil, size: 22) }
                .frame(maxWidth: .infinity, maxHeight: 360)
                .background(Color.panel)
                .allowsHitTesting(false)
                .clipShape(.rect(cornerRadius: 22))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline.bold())
                        .foregroundStyle(tour.ticket.paper.color)
                        .frame(width: 40, height: 40).background(tour.ticket.ink.color, in: .circle).padding(12)
                }
                .contentShape(.rect)
                .opens("map", in: pictures, corner: 22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open map")
    }

    private func stops(_ tour: Tour) -> some View {
        let progress = store.progress(in: id), here = progress == .finished ? tour.stops.count : progress.stop
        return VStack(alignment: .leading, spacing: 0) {
            Text("Stops").heading(.section).padding(.top, 16).padding(.bottom, 14)
            ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                Button { open(stop) } label: {
                    HStack(spacing: 14) {
                        // The number lines up with the first line of the title, however many lines follow.
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Group {
                                if stop.images.isEmpty { StopBadge(number: i + 1).opens(stop.id, in: pictures, corner: 16) } else { StopBadge(number: i + 1) }
                            }
                            .anchorPreference(key: BadgeCenters.self, value: .center) { [i: $0] }
                            // Centered on the first line's capitals, not sharing its baseline, which leaves the circle high.
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + UIFont.preferredFont(forTextStyle: .headline).capHeight / 2 }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stop.title).font(.headline)
                                if !stop.directions.isEmpty { Text(stop.directions).note().foregroundStyle(Color.soft).lineLimit(2) }
                                if let detail = stop.detailTour {
                                    Text("\(detail.stopCount) stops inside").font(.subheadline).foregroundStyle(.tint)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if stop.locked == true {
                            Image(systemName: "lock.fill").foregroundStyle(Color.soft).accessibilityLabel("In the full tour")
                        }
                        if let image = stop.images.first {
                            MediaImage(url: store.url(for: image, in: id), maxPixels: 240)
                                .frame(width: 76, height: 76).clipShape(.rect(cornerRadius: 16))
                                .opens(stop.id, in: pictures, corner: 16)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 10)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .id(stop.id)
                .accessibilityLabel("Stop \(i + 1), \(stop.title)")
            }
        }
        // One line down the whole list, as pieces drawn by each row wouldn't meet neatly.
        .backgroundPreferenceValue(BadgeCenters.self) { centers in
            GeometryReader { list in
                StopLine(badges: tour.stops.indices.compactMap { centers[$0].map { list[$0] } }, here: here).foregroundStyle(.tint)
            }
        }
    }
}

/// Where each stop's number is, for the line to run between them.
private struct BadgeCenters: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGPoint>] = [:]
    static func reduce(value: inout [Int: Anchor<CGPoint>], nextValue: () -> [Int: Anchor<CGPoint>]) { value.merge(nextValue()) { $1 } }
}

/// The walk down a list of stops, between their numbers: solid where you've been, dotted where you haven't.
private struct StopLine: View {
    let badges: [CGPoint]
    /// The stop you're at.
    let here: Int

    var body: some View {
        Canvas { context, _ in
            for (i, (from, to)) in zip(badges, badges.dropFirst()).enumerated() {
                if i < here {
                    context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .style(.foreground), lineWidth: 4)
                } else {
                    for dot in WalkDots.along([from, to], clearOf: [(from, 23), (to, 23)], every: 9) {
                        context.fill(Path(ellipseIn: CGRect(x: dot.x - 2, y: dot.y - 2, width: 4, height: 4)), with: .style(.foreground))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
