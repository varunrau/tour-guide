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
    @State private var insets = EdgeInsets()
    @State private var playing: StopSelection?

    struct StopSelection: Identifiable, Hashable { let id: String }

    var body: some View {
        Group {
            if let tour = store.tours[id] { content(tour) } else if let failure {
                ContentUnavailableView {
                    Label("Couldn’t open this tour", systemImage: "exclamationmark.triangle")
                } description: { Text(failure) } actions: { Button("Try Again") { Task { await load() } } }
            } else { ProgressView() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: id) { await load() }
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
                    .ignoresSafeArea()
                    .overlay(alignment: .bottomLeading) { heading(tour).foregroundStyle(.white).padding(28) }
            } words: { scroll(tour, showsCover: false) }
        } else { scroll(tour, showsCover: true) }
    }

    private func scroll(_ tour: Tour, showsCover: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !showsCover { Color.clear.frame(height: 0) } else if let cover = tour.cover {
                    MediaImage(url: store.url(for: cover, in: id))
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.58 + insets.top }
                        .overlay { PhotoScrim() }
                        .overlay(alignment: .bottomLeading) { heading(tour).foregroundStyle(.white).padding(20).padding(.leading, insets.leading).padding(.trailing, insets.trailing) }
                        .padding(.leading, -20 - insets.leading)
                        .padding(.trailing, -20 - insets.trailing)
                        .padding(.top, -insets.top) // reaches behind the toolbar, wherever it is
                } else { heading(tour) }
                actions(tour)
                if !tour.summary.isEmpty { Prose(text: tour.summary) }
                let photos = tour.media.filter { $0.kind == .image && $0.id != tour.coverMediaId }
                if !photos.isEmpty { PhotoGallery(photos: photos, subject: tour.title, tourID: id) }
                if !tour.stops.isEmpty {
                    if !tour.isInOnePlace { map(tour) }
                    stops(tour)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
    }

    private func content(_ tour: Tour) -> some View {
        layout(tour)
        .tint(Color(tour.accent)) // not the toolbar
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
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
        .fullScreenCover(isPresented: $showMap) { MapScreen(tour: tour, basemap: basemap) }
        .fullScreenCover(item: $playing) { StopPager(tour: tour, startingAt: $0.id) }
    }

    private func heading(_ tour: Tour) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tour.title).font(.largeTitle.bold())
            Text([tour.place, tour.author.map { "by \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).opacity(0.85)
        }
    }

    @ViewBuilder private func actions(_ tour: Tour) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { if let first = tour.stops.first { playing = .init(id: first.id) } } label: {
                    Label("Start Tour", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(tour.stops.isEmpty)
                downloadButton(tour)
            }
            .controlSize(.large).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
            if case .failed(let message) = store.downloads[id] {
                Text("Download failed. \(message)").font(.footnote).foregroundStyle(.red)
            } else if let progress = store.narrating[id] {
                Label { Text("Recording the narration, \(progress.done + 1) of \(progress.total). Keep the app open.") } icon: { ProgressView() }
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func downloadButton(_ tour: Tour) -> some View {
        if case .downloading(let progress) = store.downloads[id] {
            Button {} label: {
                Label { Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit() } icon: { ProgressView() }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).disabled(true)
        } else if store.downloaded[id] != nil, !store.updateAvailable(id) {
            Menu {
                Button("Remove Download", systemImage: "trash", role: .destructive) { store.removeDownload(id) }
            } label: { Label("Downloaded", systemImage: "checkmark").frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
        } else {
            let update = store.updateAvailable(id)
            Button { Task { await store.download(id) } } label: {
                Label(update ? "Update" : "Download", systemImage: update ? "arrow.trianglehead.2.clockwise" : "arrow.down").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityHint(ByteCountFormatter.string(fromByteCount: Int64(tour.downloadSize), countStyle: .file))
        }
    }

    private func map(_ tour: Tour) -> some View {
        Button { showMap = true } label: {
            TourMap(stops: tour.stops, basemap: basemap, offline: !store.isOnline, interactive: false, accent: tour.accent, selection: .constant(nil))
                .id(tour.accentColor) // pins are coloured once, when they're made
                .frame(height: 200)
                .allowsHitTesting(false)
                .clipShape(.rect(cornerRadius: 22))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline.bold())
                        .padding(10).glassEffect(.regular, in: .circle).padding(10)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open map")
    }

    private func stops(_ tour: Tour) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Stops").font(.title2.bold()).padding(.bottom, 6)
            ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                Button { playing = .init(id: stop.id) } label: {
                    HStack(spacing: 14) {
                        StopBadge(number: i + 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stop.title).font(.headline)
                            if !stop.directions.isEmpty { Text(stop.directions).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                            if let detail = stop.detailTour {
                                Label("\(detail.length) inside", systemImage: "plus.magnifyingglass").font(.subheadline).foregroundStyle(.tint)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let image = stop.images.first {
                            MediaImage(url: store.url(for: image, in: id), maxPixels: 240)
                                .frame(width: 76, height: 76).clipShape(.rect(cornerRadius: 16))
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop \(i + 1), \(stop.title)")
            }
        }
    }
}
