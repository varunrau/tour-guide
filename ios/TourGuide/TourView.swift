import SwiftUI

struct TourView: View {
    @Environment(Store.self) private var store
    let id: String
    /// Opened from a stop of another tour, rather than from the library or a link.
    var fromStop = false
    @State private var failure: String?
    @State private var settingFailure: String?
    @State private var basemap: Basemap?
    @State private var showMap = false
    @State private var stub = 0.0
    /// Whether the toolbar is over the ticket, rather than over the page below it.
    @State private var isOverTicket = true
    @State private var playing: StopSelection?

    /// The picture the open stop closes to: the cover, or a stop's own.
    @State private var door = ""
    @Namespace private var pictures
    @Environment(\.locale) private var locale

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
                } description: { Text(failure) } actions: { Button("Try Again") { Task { await load() } } }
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

    /// The ticket alone, for a tour that's still being fetched.
    private func opening(_ preview: Store.Preview, in page: GeometryProxy) -> some View {
        let insets = page.safeAreaInsets, color = TicketColor.of(id, accent: nil)
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Spacer()
                Text(preview.title).font(.ticket(36)).tracking(-1)
            }
            .foregroundStyle(color.ink.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .frame(height: 380 + insets.top)
            .background(color.paper.color)
            .clipShape(.rect(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
            .padding(.leading, -insets.leading).padding(.trailing, -insets.trailing).padding(.top, -insets.top)
            ProgressView().padding(40)
            Spacer(minLength: 0)
        }
        .background(color.page, ignoresSafeAreaEdges: .all)
    }

    /// The top of the page is the tour's ticket, as wide as the screen: its streets, then its name below the tear.
    private func ticket(_ tour: Tour, in page: GeometryProxy) -> some View {
        let insets = page.safeAreaInsets, color = tour.ticket, width = page.size.width + insets.leading + insets.trailing
        // Leaves the name in view below it on a short, wide screen.
        let art = min(max(width * 0.82, 300), 440, max(180, page.size.height * 0.5)) + insets.top, hasStreets = tour.mapImage == nil && !tour.isInOnePlace && !tour.stops.isEmpty
        let picture = TicketArt(tour: tour, color: color, progress: store.progress(in: id), size: CGSize(width: width, height: art), insets: EdgeInsets(top: insets.top, leading: 0, bottom: 0, trailing: 0))
        return VStack(spacing: 0) {
            if hasStreets {
                Button { showMap = true } label: {
                    picture.overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline.bold())
                            .foregroundStyle(color.paper.color)
                            .frame(width: 40, height: 40).background(color.ink.color, in: .circle).padding(18)
                    }
                    .contentShape(.rect)
                    .opens("map", in: pictures, corner: 0)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open map")
            } else { picture }
            heading(tour)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(EdgeInsets(top: 22, leading: 24 + insets.leading, bottom: 26, trailing: 24 + insets.trailing))
                .onGeometryChange(for: Double.self) { $0.size.height } action: { stub = $0 }
        }
        .frame(width: width)
        .overlay(alignment: .bottom) { Perforation(dot: 2.5).foregroundStyle(color.line.color).padding(.horizontal, 26).padding(.bottom, max(0, stub - 1.25)) }
        .foregroundStyle(color.ink.color)
        .background(color.paper.color)
        .clipShape(TicketShape(corner: 0, notch: 13, stub: stub))
        .clipShape(.rect(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous))
        .padding(.top, -insets.top)
        .padding(.leading, -insets.leading).padding(.trailing, -insets.trailing)
    }

    /// The whole page scrolls as one, on any screen: the cover across the top, then the words in a readable column.
    private func scroll(_ tour: Tour, in page: GeometryProxy) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 24) {
                    ticket(tour, in: page)
                    VStack(alignment: .leading, spacing: 26) {
                        actions()
                        if let cover = tour.cover {
                            MediaImage(url: store.url(for: cover, in: id), shape: .ratio(16 / 10))
                                .clipShape(.rect(cornerRadius: 22))
                                .opens("cover", in: pictures, corner: 22)
                        }
                        if !tour.summary.isEmpty { Prose(text: tour.summary) }
                        if !tour.photos.isEmpty { PhotoGallery(photos: tour.photos, subject: tour.title, tourID: id) }
                        if let tips = tour.tips, !tips.isEmpty { TipsSection(tips: tips) }
                        if !tour.stops.isEmpty {
                            if let plan = tour.mapImage { map(tour, plan: plan) }
                            stops(tour)
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 40)
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 330 } action: { isOverTicket = $1 }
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
                        .background(tour.ticket.page, ignoresSafeAreaEdges: [.bottom, .horizontal])
                        .overlay(alignment: .top) { Perforation(dot: 2.5).foregroundStyle(tour.ticket.pageInk.opacity(0.45)).padding(.horizontal, 20) }
                    } else { startButton(tour).padding(.horizontal, 20).padding(.bottom, 8) }
                }
            }
            // Keeps the stop that's open in view underneath, so it closes to somewhere you can see.
            .onChange(of: door) { if playing != nil, door != "cover" { reader.scrollTo(door, anchor: .center) } }
        }
        .background(tour.ticket.page, ignoresSafeAreaEdges: .all)
    }

    private func content(_ tour: Tour) -> some View {
        // Measured from outside, as a scroll view grows to fit anything too wide inside it, and would never shrink back.
        GeometryReader { scroll(tour, in: $0) }
        .tint(Color(tour.accent)) // not the toolbar
        // The clock has to stay readable over the ticket.
        .toolbarColorScheme(isOverTicket ? (tour.ticket.inkIsLight ? .dark : .light) : nil, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                offlineStatus
                if let original = store.tours[id], original.languages.count > 1 {
                    Menu("Language", systemImage: "globe") {
                        Picker("Language", selection: Binding { store.language(for: original) } set: { code in withAnimation { store.choose(code, for: id) } }) {
                            ForEach(original.languages, id: \.self) { code in
                                Group { if let name = (code ?? original.language).map(languageName) { Text(name) } else { Text("Original") } }.tag(code)
                            }
                        }
                    }
                }
                ShareLink(item: tour.shareUrl, subject: Text(tour.title))
                if tour.isOwner, store.isSignedIn {
                    Menu("Tour settings", systemImage: "ellipsis") {
                        Toggle("Anyone can edit", systemImage: "person.2", isOn: Binding { tour.anyoneCanEdit } set: { on in
                            Task { do { try await store.setAnyoneCanEdit(id, on) } catch { settingFailure = error.localizedDescription } }
                        })
                    }
                }
            }
        }
        .failureAlert("Couldn’t change that setting", message: $settingFailure)
        .fullScreenCover(isPresented: $showMap) {
            MapScreen(tour: tour, basemap: basemap)
                .navigationTransition(.zoom(sourceID: "map", in: pictures))
                .interactiveDismissDisabled() // dragging moves the map
        }
        .fullScreenCover(item: $playing) { playing in
            StopPager(tour: tour, startingAt: playing.id) { door = $0 }
                .navigationTransition(.zoom(sourceID: door, in: pictures))
        }
    }

    private func heading(_ tour: Tour) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tour.title).font(.ticket(36)).tracking(-1).lineSpacing(-3).accessibilityAddTraits(.isHeader)
            byline(tour).font(.ticket(16, .medium, like: .subheadline)).opacity(0.9)
            if tour.preview == true {
                Label("Private preview, until the place accepts it", systemImage: "lock.fill").font(.footnote).opacity(0.9)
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
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// In the navigation bar: whether the tour is saved on this phone, or how far along saving it is.
    @ViewBuilder private var offlineStatus: some View {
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
        } else if store.downloaded[id] != nil {
            Menu("Available offline", systemImage: "arrow.down.circle.fill") {
                Text("Available offline")
            }
        }
    }

    private func start(_ tour: Tour) {
        if let first = tour.stops.first { door = tour.cover == nil ? first.id : "cover"; playing = .init(id: first.id) }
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
                .background(tour.ticket.panel)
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
            Text("Stops").font(.heading(.title2)).padding(.bottom, 14)
            ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                Button { door = stop.id; playing = .init(id: stop.id) } label: {
                    HStack(spacing: 14) {
                        // The number lines up with the first line of the title, however many lines follow.
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Group {
                                if stop.images.isEmpty { StopBadge(number: i + 1).opens(stop.id, in: pictures, corner: 16) } else { StopBadge(number: i + 1) }
                            }
                            .anchorPreference(key: BadgeCenter.self, value: .center) { $0 }
                            // Centered on the first line's capitals, not sharing its baseline, which leaves the circle high.
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + UIFont.preferredFont(forTextStyle: .headline).capHeight / 2 }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stop.title).font(.headline)
                                if !stop.directions.isEmpty { Text(stop.directions).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                                if let detail = stop.detailTour {
                                    Text("\(detail.stopCount) stops inside").font(.subheadline).foregroundStyle(.tint)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if stop.locked == true {
                            Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityLabel("In the full tour")
                        }
                        if let image = stop.images.first {
                            MediaImage(url: store.url(for: image, in: id), maxPixels: 240)
                                .frame(width: 76, height: 76).clipShape(.rect(cornerRadius: 16))
                                .opens(stop.id, in: pictures, corner: 16)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 10)
                    .backgroundPreferenceValue(BadgeCenter.self, alignment: .leading) { center in
                        GeometryReader { row in
                            StopLine(before: i == 0 ? nil : i <= here, after: i == tour.stops.count - 1 ? nil : i < here, badge: center.map { row[$0].y } ?? 0)
                                .foregroundStyle(.tint)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .id(stop.id)
                .accessibilityLabel("Stop \(i + 1), \(stop.title)")
            }
        }
    }
}

/// Where a stop's number sits in its row, for the line to run through.
private struct BadgeCenter: PreferenceKey {
    static let defaultValue: Anchor<CGPoint>? = nil
    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) { value = value ?? nextValue() }
}

/// The walk down a list of stops, behind their numbers: solid where you've been, dotted where you haven't.
private struct StopLine: View {
    /// Whether the way to this stop, and on to the next, has been walked. Nil where there isn't one.
    let before: Bool?
    let after: Bool?
    /// How far down the row its number is.
    let badge: Double

    var body: some View {
        Canvas { context, size in
            for (walked, from, to) in [(before, 0, badge), (after, badge, size.height)] {
                guard let walked else { continue }
                // Dots keep their rhythm from one row to the next.
                let line = Path { $0.move(to: CGPoint(x: 16, y: from)); $0.addLine(to: CGPoint(x: 16, y: to)) }
                context.stroke(line, with: .style(.foreground), style: StrokeStyle(lineWidth: 4, lineCap: walked ? .butt : .round, dash: walked ? [] : [0.01, 9]))
            }
        }
        .frame(width: 32)
        .accessibilityHidden(true)
    }
}
