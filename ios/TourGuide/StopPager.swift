import MapKit
import SwiftUI

/// Swipe between stops while the player stays put at the bottom.
struct StopPager: View {
    @Environment(Store.self) private var store
    @Environment(AudioGuide.self) private var audio
    @Environment(\.dismiss) private var dismiss
    let tour: Tour
    @State private var current: String

    init(tour: Tour, startingAt id: String) {
        self.tour = tour
        _current = State(initialValue: id)
    }

    private var index: Int { tour.stops.firstIndex { $0.id == current } ?? 0 }

    var body: some View {
        NavigationStack {
            // A paged TabView can ignore a change of selection made while the player is updating.
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                        StopPage(stop: stop, number: i + 1, tourID: tour.id).containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding { current } set: { if let id = $0 { current = id } })
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom) { PlayerBar(index: index, count: tour.stops.count, go: go) }
            .navigationTitle("Stop \(index + 1) of \(tour.stops.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Directions", systemImage: "figure.walk") { openDirections() }
                }
            }
        }
        .onChange(of: current, initial: true) { audio.prepare(stop: tour.stops[index], tour: tour, store: store) }
        .onAppear { audio.onSkip = { step in go(step); audio.play() } }
        .onDisappear {
            audio.onSkip = nil
            audio.unload()
        }
    }

    private func go(_ step: Int) {
        guard tour.stops.indices.contains(index + step) else { return }
        let stop = tour.stops[index + step]
        // Prepare now rather than on the change callback, which waits for the screen to be on.
        audio.prepare(stop: stop, tour: tour, store: store)
        withAnimation { current = stop.id }
    }

    private func openDirections() {
        let stop = tour.stops[index]
        let item = MKMapItem(location: CLLocation(latitude: stop.lat, longitude: stop.lng), address: nil)
        item.name = stop.title
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}

private struct StopPage: View {
    @Environment(Store.self) private var store
    let stop: Stop
    let number: Int
    let tourID: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !stop.images.isEmpty { images }
                HStack(alignment: .top, spacing: 12) {
                    StopBadge(number: number, size: 36)
                    Text(stop.title).font(.title.bold()).fontDesign(.rounded)
                }
                if !stop.directions.isEmpty {
                    Label(stop.directions, systemImage: "signpost.right").font(.subheadline).foregroundStyle(.secondary)
                }
                Prose(text: stop.text)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    private var images: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(stop.images) { image in
                    VStack(alignment: .leading, spacing: 6) {
                        MediaImage(url: store.url(for: image, in: tourID))
                            .aspectRatio(4 / 3, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 22))
                            .accessibilityElement().accessibilityLabel(image.caption.isEmpty ? "Photo of \(stop.title)" : image.caption).accessibilityAddTraits(.isImage)
                        let note = [image.caption, image.credit].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
                    }
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(stop.images.count > 1 ? .visible : .hidden)
        .scrollDisabled(stop.images.count < 2)
    }
}

private struct PlayerBar: View {
    @Environment(AudioGuide.self) private var audio
    let index: Int
    let count: Int
    let go: (Int) -> Void
    @State private var dragging: Double?

    var body: some View {
        VStack(spacing: 8) {
            if audio.tracks.count > 1 {
                Menu {
                    ForEach(Array(audio.tracks.enumerated()), id: \.offset) { i, track in Button(track.title) { audio.play(track: i) } }
                } label: {
                    Label(audio.tracks[audio.index].title, systemImage: "chevron.up.chevron.down").font(.subheadline).lineLimit(1)
                }
            }
            if audio.tracks.isEmpty { Text("This stop has no voice note, and the app’s guide only speaks English.").font(.footnote).foregroundStyle(.secondary) }
            if audio.isPreparing, audio.isNarrated { Text("Recording the narration. The first one can take a minute.").font(.footnote).foregroundStyle(.secondary) }
            if audio.failed { Text("This voice note couldn’t be played.").font(.footnote).foregroundStyle(.red) }
            HStack(spacing: 10) {
                Text(clock(dragging ?? audio.elapsed))
                Slider(value: Binding { dragging ?? audio.elapsed } set: { dragging = $0 }, in: 0...max(audio.duration, 1)) { editing in
                    if !editing, let target = dragging { audio.seek(to: target); dragging = nil }
                }
                .disabled(audio.duration == 0)
                .accessibilityLabel("Position")
                Text(audio.duration > 0 ? clock(audio.duration) : "–:––")
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            HStack(spacing: 44) {
                Button("Previous stop", systemImage: "backward.end.fill") { go(-1) }.disabled(index == 0)
                Button { audio.toggle() } label: {
                    ZStack {
                        Circle().fill(Color.accentColor)
                        if audio.isPreparing { ProgressView().tint(Color(.systemBackground)) } else {
                            Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill").font(.title2).foregroundStyle(Color(.systemBackground))
                        }
                    }
                    .frame(width: 60, height: 60)
                }
                .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")
                .disabled(audio.tracks.isEmpty)
                Button("Next stop", systemImage: "forward.end.fill") { go(1) }.disabled(index == count - 1)
            }
            .labelStyle(.iconOnly).font(.title2)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
        .padding(.horizontal, 12)
    }
}
