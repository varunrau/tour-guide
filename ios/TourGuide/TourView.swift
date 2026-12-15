import SwiftUI

struct TourView: View {
    @Environment(Store.self) private var store
    let id: String
    @State private var failure: String?
    @State private var settingFailure: String?
    @State private var basemap: Basemap?
    @State private var showMap = false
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
        do { try await store.load(id) } catch is CancellationError {} catch { failure = error.localizedDescription }
    }

    private func content(_ tour: Tour) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let cover = tour.cover {
                    MediaImage(url: store.url(for: cover, in: id))
                        .aspectRatio(4 / 3, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 22))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(tour.title).font(.largeTitle.bold()).fontDesign(.rounded)
                    Text([tour.place, tour.author.map { "by \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
                actions(tour)
                if !tour.summary.isEmpty { Prose(text: tour.summary) }
                if !tour.stops.isEmpty {
                    map(tour)
                    stops(tour)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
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
            .controlSize(.large).font(.headline)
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
            TourMap(stops: tour.stops, basemap: basemap, offline: !store.isOnline, interactive: false, selection: .constant(nil))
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
            Text("Stops").font(.title2.bold()).fontDesign(.rounded).padding(.bottom, 6)
            ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                Button { playing = .init(id: stop.id) } label: {
                    HStack(spacing: 14) {
                        StopBadge(number: i + 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stop.title).font(.headline)
                            if !stop.directions.isEmpty { Text(stop.directions).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let image = stop.images.first {
                            MediaImage(url: store.url(for: image, in: id), maxPixels: 240)
                                .frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 12))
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
