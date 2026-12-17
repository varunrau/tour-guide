import SwiftUI

struct TourView: View {
    @Environment(Store.self) private var store
    @Environment(\.horizontalSizeClass) private var width
    let id: String
    /// Opened from a stop of another tour, rather than from the library or a link.
    var fromStop = false
    @State private var failure: String?
    @State private var settingFailure: String?
    @State private var basemap: Basemap?
    @State private var showMap = false
    @State private var showProgress = false
    @State private var forecast: Forecast?
    @State private var insets = EdgeInsets()
    @State private var playing: StopSelection?

    /// The picture the open stop closes to: the cover, or a stop's own.
    @State private var door = ""
    @Namespace private var pictures

    struct StopSelection: Identifiable, Hashable { let id: String }

    var body: some View {
        Group {
            if let tour = store.tours[id] { content(tour.translated(to: store.language(for: tour))) } else if let failure {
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
        // The weather where the tour starts: again when the connection comes back, and every quarter of an hour.
        .task(id: "\(store.tours[id]?.stops.first?.coordinate.latitude ?? 0) \(store.isOnline)") {
            guard store.isOnline, let start = store.tours[id]?.stops.first?.coordinate else { return }
            while !Task.isCancelled {
                if let fresh = try? await Forecast.load(at: start) { withAnimation { forecast = fresh } }
                try? await Task.sleep(for: .seconds(900))
            }
        }
        .task(id: store.downloaded[id]) { basemap = store.downloaded[id] == nil ? nil : await store.basemap(id) }
    }

    private func load() async {
        failure = nil
        defer { Task { await store.narrate(id) } } // picks up where an interrupted recording left off
        do { try await store.load(id, fromStop: fromStop) } catch is CancellationError {} catch { failure = error.localizedDescription }
    }

    @ViewBuilder private func layout(_ tour: Tour) -> some View {
        if width == .regular, let cover = tour.cover {
            Panes {
                MediaImage(url: store.url(for: cover, in: id))
                    .overlay { PhotoScrim() }
                    .opens("cover", in: pictures, corner: 0)
                    .ignoresSafeArea()
                    .overlay(alignment: .bottomLeading) { heading(tour).foregroundStyle(.white).padding(28) }
            } words: { scroll(tour, showsCover: false) }
        } else { scroll(tour, showsCover: true) }
    }

    /// The cover and title alone, for a tour that's still being fetched.
    private func opening(_ preview: Store.Preview) -> some View {
        VStack(spacing: 40) {
            MediaImage(url: preview.cover)
                .containerRelativeFrame(.vertical) { height, _ in height * 0.58 + insets.top }
                .overlay { PhotoScrim() }
                .overlay(alignment: .bottomLeading) {
                    Text(preview.title).font(.largeTitle.bold()).foregroundStyle(.white).padding(20).padding(.leading, insets.leading).padding(.trailing, insets.trailing)
                }
                .padding(.leading, -insets.leading).padding(.trailing, -insets.trailing).padding(.top, -insets.top)
            ProgressView()
            Spacer(minLength: 0)
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
    }

    private func scroll(_ tour: Tour, showsCover: Bool) -> some View {
        ScrollViewReader { page in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !showsCover { Color.clear.frame(height: 0) } else if let cover = tour.cover {
                        MediaImage(url: store.url(for: cover, in: id))
                            .containerRelativeFrame(.vertical) { height, _ in height * 0.58 + insets.top }
                            .overlay { PhotoScrim() }
                            .overlay(alignment: .bottomLeading) { heading(tour).foregroundStyle(.white).padding(20).padding(.leading, insets.leading).padding(.trailing, insets.trailing) }
                            .opens("cover", in: pictures, corner: 0)
                            .padding(.leading, -20 - insets.leading)
                            .padding(.trailing, -20 - insets.trailing)
                            .padding(.top, -insets.top) // reaches behind the toolbar, wherever it is
                    } else { heading(tour) }
                    actions(tour)
                    if let forecast { WeatherButton(place: tour.placeName, forecast: forecast) }
                    if !tour.summary.isEmpty { Prose(text: tour.summary) }
                    if !tour.photos.isEmpty { PhotoGallery(photos: tour.photos, subject: tour.title, tourID: id) }
                    if let tips = tour.tips, !tips.isEmpty { TipsSection(tips: tips) }
                    if !tour.stops.isEmpty {
                        if tour.mapImage != nil || !tour.isInOnePlace { map(tour) }
                        stops(tour)
                    }
                    if let restaurants = tour.restaurants, !restaurants.isEmpty { RestaurantsSection(restaurants: restaurants) }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
            // Keeps the stop that's open in view underneath, so it closes to somewhere you can see.
            .onChange(of: door) { if playing != nil, door != "cover" { page.scrollTo(door, anchor: .center) } }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
    }

    private func content(_ tour: Tour) -> some View {
        layout(tour)
        .tint(Color(tour.accent)) // not the toolbar
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let original = store.tours[id], original.languages.count > 1 {
                    Menu("Language", systemImage: "globe") {
                        Picker("Language", selection: Binding { store.language(for: original) } set: { code in withAnimation { store.choose(code, for: id) } }) {
                            ForEach(original.languages, id: \.self) { code in
                                Text(code.map(languageName) ?? original.language.map(languageName) ?? "Original").tag(code)
                            }
                        }
                    }
                }
                downloadButton(tour)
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
            Text(tour.title).font(.largeTitle.bold())
            Text([tour.place, tour.author.map { "by \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).opacity(0.85)
        }
    }

    @ViewBuilder private func actions(_ tour: Tour) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            startButton(tour).controlSize(.large).font(.headline).lineLimit(1)
            if case .failed(let message) = store.downloads[id] {
                Text("Download failed. \(message)").font(.footnote).foregroundStyle(.red)
            } else if let progress = store.narrating[id] {
                Label { Text("Recording the narration, \(progress.done + 1) of \(progress.total). Keep the app open.") } icon: { ProgressView() }
                    .font(.footnote).foregroundStyle(.secondary)
            } else if store.downloaded[id] != nil, store.updateAvailable(id) {
                if case .downloading(let progress) = store.downloads[id] {
                    Text("Updating, \(progress, format: .percent.precision(.fractionLength(0)))").monospacedDigit().font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button { Task { await store.download(id) } } label: {
                        Label("Update available", systemImage: "arrow.trianglehead.2.clockwise").font(.footnote).foregroundStyle(.secondary)
                            .padding(.vertical, 12).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.vertical, -12)
                }
            }
        }
    }

    private func startButton(_ tour: Tour) -> some View {
        Button { if let first = tour.stops.first { door = tour.cover == nil ? first.id : "cover"; playing = .init(id: first.id) } } label: {
            Label("Start Tour", systemImage: "play.fill").fixedSize().frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(tour.stops.isEmpty)
    }

    /// Every state is the same size, so the toolbar holds still as a download starts and finishes.
    @ViewBuilder private func downloadButton(_ tour: Tour) -> some View {
        let progress: Double? = if case .downloading(let done) = store.downloads[id] { done } else { nil }
        let done = store.downloaded[id] != nil
        // An open bubble stays until it's closed, saying when the download has finished. Taking its button away
        // while it's open would take the whole toolbar group with it.
        if progress != nil || showProgress {
            Button { showProgress = true } label: {
                Image(systemName: done ? "arrow.down.circle.fill" : "arrow.down.circle").opacity(progress == nil ? 1 : 0).overlay { if progress != nil { ProgressView() } }
            }
            .accessibilityLabel(progress != nil ? "Downloading" : done ? "Downloaded" : "Download")
            .accessibilityValue(progress.map { Text($0, format: .percent.precision(.fractionLength(0))) } ?? Text(""))
            .popover(isPresented: $showProgress) {
                Group {
                    if let progress { Text("\(Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()) downloaded") } else if done {
                        Label("Downloaded", systemImage: "checkmark")
                    } else { Text("Download failed") }
                }
                .font(.headline).padding(.horizontal, 20).padding(.vertical, 14)
                .presentationCompactAdaptation(.popover)
            }
        } else if store.downloaded[id] != nil {
            Menu("Downloaded", systemImage: "arrow.down.circle.fill") {
                if store.updateAvailable(id) { Button("Update", systemImage: "arrow.trianglehead.2.clockwise") { Task { await store.download(id) } } }
                if store.isPartOfDownload(id) { Text("Included with the tour it’s part of") } else {
                    Button("Remove Download", systemImage: "trash", role: .destructive) { store.removeDownload(id) }
                }
            }
        } else {
            Button("Download", systemImage: "arrow.down.circle") { Task { await store.download(id) } }
                .accessibilityHint(ByteCountFormatter.string(fromByteCount: Int64(tour.downloadSize), countStyle: .file))
        }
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
            Text("Stops").font(.title2.bold()).padding(.bottom, 6)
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
                                    Label("\(detail.length) inside", systemImage: "plus.magnifyingglass").font(.subheadline).foregroundStyle(.tint)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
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
