import MapKit
import SwiftUI

/// Swipe between stops while the player stays put at the bottom. On a wide screen each stop's photos
/// sit beside its text instead.
struct StopPager: View {
    @Environment(Store.self) private var store
    @Environment(AudioGuide.self) private var audio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    let tour: Tour
    @State private var current: String
    /// The tour opened from a stop, and tours opened from that.
    @State private var path: [String] = []
    @State private var leftOffAt = 0.0
    /// What was tapped to open the tour inside: a picture or a button.
    @State private var door = ""
    @Namespace private var pictures
    @State private var conversation = Conversation()
    @State private var isAsking = false
    /// Room for controls at the sides: an iPhone Duo's outer screen, or a phone on its side.
    @State private var sides = EdgeInsets()

    /// Tells the screen underneath which stop this would close to.
    private let moved: (String) -> Void

    init(tour: Tour, startingAt id: String, moved: @escaping (String) -> Void) {
        (self.tour, self.moved) = (tour, moved)
        _current = State(initialValue: id)
    }

    private var index: Int { tour.stops.firstIndex { $0.id == current } ?? 0 }
    private var stop: Stop { tour.stops[index] }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if width == .regular { spread } else { pages } }
                .tint(Color(tour.accent)) // not the toolbar
                .navigationTitle("Stop \(index + 1) of \(tour.stops.count)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") { dismiss() } }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if Assistant.availability != .unsupported { Button("Ask", systemImage: "questionmark.bubble") { isAsking = true } }
                        if !tour.isInOnePlace { Button("Directions", systemImage: "figure.walk") { openDirections() } }
                    }
                }
                .background(Color(.systemBackground))
                .navigationDestination(for: String.self) { TourView(id: $0, fromStop: true).navigationTransition(.zoom(sourceID: door, in: pictures)) }
        }
        .sheet(isPresented: $isAsking) {
            AskView(tour: tour, stop: stop, conversation: conversation).tint(Color(tour.accent)).fontDesign(.serif)
        }
        // The photo viewer's clear background would otherwise apply to this screen too.
        .background(Color(.systemBackground), ignoresSafeAreaEdges: .all)
        .presentationBackground(Color(.systemBackground))
        .interactiveDismissDisabled(audio.isPlaying) // pulling down by accident would stop the voice
        .onChange(of: current, initial: true) { old, new in
            audio.prepare(stop: stop, tour: tour, store: store)
            if old != new { moved(new) }
        }
        .onChange(of: path.isEmpty) { _, isBack in
            guard isBack else { return }
            // The tour inside may have used the player. Carry on from where this one was.
            audio.prepare(stop: stop, tour: tour, store: store, at: leftOffAt)
            takeSkips()
        }
        .onAppear {
            store.startTouring()
            takeSkips()
        }
        .onDisappear {
            store.stopTouring()
            audio.onSkip = nil
            audio.unload()
        }
    }

    private var pages: some View {
        // A paged TabView can ignore a change of selection made while the player is updating.
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                    StopPage(stop: stop, number: i + 1, tourID: tour.id, pictures: pictures) { goInside($0, from: stop.id) }
                        .safeAreaPadding(sides)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding { current } set: { if let id = $0 { current = id } })
        .scrollIndicators(.hidden)
        .ignoresSafeArea(.container, edges: .horizontal) // pages are as wide as the screen, so the next one stays out of sight
        .onGeometryChange(for: EdgeInsets.self) { EdgeInsets(top: 0, leading: $0.safeAreaInsets.leading, bottom: 0, trailing: $0.safeAreaInsets.trailing) } action: { sides = $0 }
        .safeAreaInset(edge: .bottom) { player }
    }

    @ViewBuilder private var spread: some View {
        if stop.gallery.isEmpty { words.frame(maxWidth: 640).frame(maxWidth: .infinity) } else {
            Panes {
                ScrollView {
                    StopPhotos(stop: stop, tourID: tour.id, isWide: true).padding(20)
                }
                .defaultScrollAnchor(.center, for: .alignment) // a single photo sits in the middle
                .id(stop.id)
            } words: { words }
        }
    }

    private var words: some View {
        StopPage(stop: stop, number: index + 1, tourID: tour.id, showsPhotos: false, pictures: pictures) { goInside($0, from: stop.id) }
            .id(stop.id)
            .safeAreaInset(edge: .bottom) { player }
    }

    private var player: some View {
        PlayerBar(index: index, count: tour.stops.count, inside: stop.detailTour, pictures: pictures, goInside: { goInside($0, from: "button") }, go: go)
    }

    private func takeSkips() { audio.onSkip = { step in go(step); audio.play() } }

    private func goInside(_ detail: DetailTour, from door: String) {
        self.door = door
        leftOffAt = audio.elapsed
        audio.pause()
        path = [detail.id]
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

private struct StopPhotos: View {
    let stop: Stop
    let tourID: String
    var isWide = false

    var body: some View {
        // A tall pane has room for every photo at once, so nothing needs swiping.
        PhotoGallery(photos: stop.gallery, layout: isWide && stop.layout == .carousel ? .stack : stop.layout, subject: stop.title, tourID: tourID)
    }
}

private struct StopPage: View {
    @Environment(AudioGuide.self) private var audio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let stop: Stop
    let number: Int
    let tourID: String
    var showsPhotos = true
    let pictures: Namespace.ID
    let goInside: (DetailTour) -> Void
    @State private var position = ScrollPosition()
    @State private var height = 0.0
    /// Whether the page keeps the words being spoken in view. Scrolling by hand stops that.
    @State private var follows = true
    @State private var line: CGFloat?
    private let text: SpokenText

    init(stop: Stop, number: Int, tourID: String, showsPhotos: Bool = true, pictures: Namespace.ID, goInside: @escaping (DetailTour) -> Void) {
        (self.stop, self.number, self.tourID, self.showsPhotos, self.pictures, self.goInside) = (stop, number, tourID, showsPhotos, pictures, goInside)
        text = SpokenText(stop.text)
    }

    private var isPlaying: Bool { audio.stopID == stop.id && audio.isPlaying }
    private var word: Int? { audio.stopID == stop.id ? audio.word : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if showsPhotos, !stop.gallery.isEmpty { StopPhotos(stop: stop, tourID: tourID) }
                HStack(alignment: .top, spacing: 12) {
                    StopBadge(number: number, size: 38)
                    Text(stop.title).font(.title.bold())
                }
                if !stop.directions.isEmpty {
                    Label { Text(stop.directions) } icon: { Image(systemName: "figure.walk").foregroundStyle(.tint) }
                        .font(.subheadline)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.tint.opacity(0.1), in: .rect(cornerRadius: 16))
                }
                if audio.stopID == stop.id, audio.canFollow {
                    FollowText(text: text, word: word) { word in
                        follows = true
                        audio.play(fromWord: word)
                    } lineMoved: { line = $0; follow() } after: { inline($0) }
                } else { Prose(text: stop.text, leads: true, after: inline) }
                if let detail = stop.detailTour { DetailCard(detail: detail, door: stop.id, pictures: pictures) { goInside(detail) } }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .coordinateSpace(.named("page"))
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Double.self) { $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom } action: { height = $1 }
        .onScrollPhaseChange { _, phase in if phase == .interacting, isPlaying { follows = false } }
        .onChange(of: isPlaying) { if isPlaying { follows = true; follow() } }
        .overlay(alignment: .bottom) {
            if isPlaying, word != nil, !follows {
                Button { follows = true; follow() } label: {
                    Label("Follow Along", systemImage: "text.line.first.and.arrowtriangle.forward").font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
                }
                .buttonStyle(.glassProminent)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .animation(.default, value: follows)
    }

    /// The photos the text has placed after one of its paragraphs.
    private func inline(_ paragraph: Int) -> AnyView {
        let photos = stop.photos(after: paragraph, of: text.paragraphs.count)
        return AnyView(Group {
            if !photos.isEmpty { PhotoGallery(photos: photos, layout: .stack, subject: stop.title, tourID: tourID).padding(.vertical, 6) }
        })
    }

    /// Keeps the line being spoken about a third of the way down.
    private func follow() {
        guard follows, isPlaying, let line, height > 0 else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.9, bounce: 0.1)) { position.scrollTo(y: max(0, line - height * 0.36)) }
    }
}

/// Offers the tour inside a stop.
private struct DetailCard: View {
    @Environment(Store.self) private var store
    let detail: DetailTour
    let door: String
    let pictures: Namespace.ID
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                if let cover = store.coverURL(for: detail) {
                    MediaImage(url: cover, maxPixels: 300).frame(width: 84, height: 84).clipShape(.rect(cornerRadius: 14))
                        .opens(door, in: pictures, corner: 14)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Go deeper").font(.subheadline).foregroundStyle(.tint)
                    Text(detail.title).font(.headline)
                    Text(detail.length).font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Go deeper: \(detail.title), \(detail.length)")
        .accessibilityAddTraits(.isButton)
    }
}

private struct PlayerBar: View {
    @Environment(AudioGuide.self) private var audio
    let index: Int
    let count: Int
    let inside: DetailTour?
    let pictures: Namespace.ID
    let goInside: (DetailTour) -> Void
    let go: (Int) -> Void
    @State private var dragging: Double?

    var body: some View {
        VStack(spacing: 8) {
            if let inside {
                Button { goInside(inside) } label: {
                    Label("Go deeper · \(inside.length)", systemImage: "plus.magnifyingglass").font(.subheadline.weight(.semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .opens("button", in: pictures, corner: 22)
                .accessibilityHint(inside.title)
            }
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
                Slider(value: Binding { dragging ?? (audio.duration > 0 ? audio.elapsed : 0) } set: { dragging = $0 }, in: 0...max(audio.duration, 1)) { editing in
                    if !editing, let target = dragging { audio.seek(to: target); dragging = nil }
                }
                .disabled(audio.duration == 0)
                .accessibilityLabel("Position")
                Text(audio.duration > 0 ? clock(audio.duration) : "–:––")
                Menu {
                    Picker("Speed", selection: Binding { audio.rate } set: { audio.rate = $0 }) {
                        ForEach(AudioGuide.rates, id: \.self) { Text(speed($0)).tag($0) }
                    }
                } label: {
                    Text(speed(audio.rate)).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(.fill.tertiary, in: .capsule)
                }
                .accessibilityLabel("Playback speed")
                .accessibilityValue(speed(audio.rate))
            }
            .font(.caption).fontDesign(.default).monospacedDigit().foregroundStyle(.secondary)
            HStack(spacing: 44) {
                Button("Previous stop", systemImage: "backward.end.fill") { go(-1) }.disabled(index == 0)
                Button { audio.toggle() } label: {
                    ZStack {
                        Circle().fill(.tint)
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
