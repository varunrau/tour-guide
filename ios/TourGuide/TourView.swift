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
    @State private var insets = EdgeInsets()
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
            } else if let preview = store.preview(of: id) { opening(preview) } else { ProgressView() }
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

    /// The cover and title alone, for a tour that's still being fetched.
    private func opening(_ preview: Store.Preview) -> some View {
        VStack(spacing: 24) {
            MediaImage(url: preview.cover)
                .containerRelativeFrame(.vertical) { _, _ in UIScreen.main.bounds.width * 9/16 + insets.top }
                .padding(.leading, -insets.leading).padding(.trailing, -insets.trailing).padding(.top, -insets.top)
            VStack(alignment: .leading, spacing: 6) {
                Text(preview.title).font(.heading(.largeTitle))
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 20)
            ProgressView()
            Spacer(minLength: 0)
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
    }

    /// The whole page scrolls as one, on any screen: the cover across the top, then the words in a readable column.
    private func scroll(_ tour: Tour) -> some View {
        ScrollViewReader { page in
            ScrollView {
                VStack(spacing: 24) {
                    if let cover = tour.cover {
                        MediaImage(url: store.url(for: cover, in: id))
                            .containerRelativeFrame(.vertical) { _, _ in UIScreen.main.bounds.width * 9/16 + insets.top }
                            .opens("cover", in: pictures, corner: 0)
                            .padding(.leading, -insets.leading)
                            .padding(.trailing, -insets.trailing)
                            .padding(.top, -insets.top)
                    }
                    VStack(alignment: .leading, spacing: 24) {
                        heading(tour)
                        actions()
                        if !tour.summary.isEmpty { Prose(text: tour.summary) }
                        if !tour.photos.isEmpty { PhotoGallery(photos: tour.photos, subject: tour.title, tourID: id) }
                        if let tips = tour.tips, !tips.isEmpty { TipsSection(tips: tips) }
                        if !tour.stops.isEmpty {
                            if tour.mapImage != nil || !tour.isInOnePlace { map(tour) }
                            stops(tour)
                        }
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
                            BuyTourButton(tour: tour)
                            Button("Try the First Stop") { start(tour) }.font(.subheadline.weight(.semibold)).padding(.vertical, 4)
                        }
                    } else { startButton(tour) }
                }
                .padding(.horizontal, 20).padding(.bottom, 8)
            }
            // Keeps the stop that's open in view underneath, so it closes to somewhere you can see.
            .onChange(of: door) { if playing != nil, door != "cover" { page.scrollTo(door, anchor: .center) } }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
    }

    private func content(_ tour: Tour) -> some View {
        scroll(tour)
        .tint(Color(tour.accent)) // not the toolbar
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
        VStack(alignment: .leading, spacing: 6) {
            Text(tour.title).font(.heading(.largeTitle))
            byline(tour).font(.subheadline).opacity(0.85)
            if tour.preview == true {
                Label("Private preview, until the place accepts it", systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary)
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
            Label("Start Tour", systemImage: "play.fill").frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .font(.headline)
        .disabled(tour.stops.isEmpty)
    }

    private func map(_ tour: Tour) -> some View {
        Button { showMap = true } label: {
            Group {
                if let plan = tour.mapImage {
                    MediaImage(url: store.url(for: plan, in: id), shape: .natural)
                        .overlay { PlanPins(stops: tour.stops, selection: nil, size: 22) }
                        .frame(maxWidth: .infinity, maxHeight: 360)
                        .background(Color(.secondarySystemBackground))
                } else {
                    TourMap(stops: tour.stops, basemap: basemap, offline: !store.isOnline, interactive: false, accent: tour.accent, selection: .constant(nil))
                        .id(tour.accentColor) // pins are coloured once, when they're made
                        .frame(height: 200)
                }
            }
            .allowsHitTesting(false)
            .clipShape(.rect(cornerRadius: 22))
            .overlay(alignment: .topTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline.bold())
                    .padding(10).glassEffect(.regular, in: .circle).padding(10)
            }
            .contentShape(.rect)
            .opens("map", in: pictures, corner: 22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open map")
    }

    private func stops(_ tour: Tour) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Stops").font(.heading(.title2)).padding(.bottom, 20)
            ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                Button { door = stop.id; playing = .init(id: stop.id) } label: {
                    HStack(spacing: 14) {
                        // The number lines up with the first line of the title, however many lines follow.
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Group {
                                if stop.images.isEmpty { StopBadge(number: i + 1).opens(stop.id, in: pictures, corner: 16) } else { StopBadge(number: i + 1) }
                            }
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
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .id(stop.id)
                .accessibilityLabel("Stop \(i + 1), \(stop.title)")
            }
        }
    }
}
