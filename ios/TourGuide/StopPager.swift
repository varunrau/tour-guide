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
    /// Room for controls at the sides: an iPhone Duo's outer screen, or a phone on its side.
    @State private var sides = EdgeInsets()

    /// Tells the screen underneath which stop this would close to.
    private let moved: (String) -> Void

    init(tour: Tour, startingAt id: String, moved: @escaping (String) -> Void) {
        (self.tour, self.moved) = (tour, moved)
        _current = State(initialValue: id)
    }

    private var color: TicketColor { tour.ticket }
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
                    ToolbarItem(placement: .topBarTrailing) { ShareLink(item: tour.shareUrl.appending(path: stop.id), subject: Text(stop.title)) }
                }
                .background(Color.paper, ignoresSafeAreaEdges: .all)
                .navigationDestination(for: String.self) { TourView(id: $0, fromStop: true).navigationTransition(.zoom(sourceID: door, in: pictures)) }
        }
        // The photo viewer's clear background would otherwise apply to this screen too.
        .background(Color.paper, ignoresSafeAreaEdges: .all)
        .presentationBackground(Color.paper)
        .interactiveDismissDisabled(audio.isPlaying) // pulling down by accident would stop the voice
        .onChange(of: current, initial: true) { old, new in
            listen(to: stop)
            store.heard(new, in: tour.id)
            if old != new { moved(new) }
            if path.isEmpty { takeSkips() }
        }
        .onChange(of: path.isEmpty) { _, isBack in
            guard isBack else { return }
            // The tour inside may have used the player. Carry on from where this one was.
            listen(to: stop, at: leftOffAt)
            takeSkips()
        }
        .onChange(of: store.touring) { old, new in
            // The tour on one of these pages had its stops open over this one, which leaves the player empty.
            guard new < old, path.isEmpty else { return }
            listen(to: stop)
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
                    page(stop, number: i + 1)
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

    private var spread: some View { words.frame(maxWidth: 640).frame(maxWidth: .infinity) }

    private var words: some View {
        page(stop, number: index + 1)
            .id(stop.id)
            .safeAreaInset(edge: .bottom) { player }
    }

    /// A stop with a tour inside shows that tour's page, rather than its own.
    @ViewBuilder private func page(_ stop: Stop, number: Int) -> some View {
        if let detail = Self.inside(stop) {
            TourView(id: detail.id, fromStop: true) { goInside($0, from: detail.id) }
        } else {
            StopPage(stop: stop, number: number, tourID: tour.id, isWalk: !tour.isInOnePlace, pictures: pictures, lockedIn: stop.locked == true ? tour : nil) { goInside($0, from: stop.id) }
        }
    }

    private static func inside(_ stop: Stop) -> DetailTour? { stop.locked == true ? nil : stop.detailTour }

    /// Readies the voice for the stop that's showing; a tour's page has none of its own.
    private func listen(to stop: Stop, at seconds: Double = 0) {
        if Self.inside(stop) == nil { audio.prepare(stop: stop, tour: tour, store: store, at: seconds) } else { audio.unload() }
    }

    private var player: some View {
        PlayerBar(color: color, index: index, count: tour.stops.count, inside: Self.inside(stop) == nil ? stop.detailTour : nil, listens: Self.inside(stop) == nil, pictures: pictures, goInside: { goInside($0, from: "button") }, go: go)
    }

    /// AirPods' double tap, and next on the lock screen, go on to the next stop; triple tap goes back.
    private func takeSkips() {
        audio.onSkip = { step in go(step); audio.play() }
        audio.allowSkips(next: index + 1 < tour.stops.count, previous: index > 0)
    }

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
        listen(to: stop)
        withAnimation { current = stop.id }
    }
}

private struct StopPage: View {
    @Environment(AudioGuide.self) private var audio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let stop: Stop
    let number: Int
    let tourID: String
    /// Whether it's a walk to get here, rather than a few steps inside the same building.
    let isWalk: Bool
    let pictures: Namespace.ID
    /// The tour to buy, when this stop is held back until then.
    var lockedIn: Tour?
    let goInside: (DetailTour) -> Void
    @State private var position = ScrollPosition()
    @State private var height = 0.0
    /// Whether the page keeps the words being spoken in view. Scrolling by hand stops that.
    @State private var follows = true
    @State private var line: CGFloat?
    private let text: SpokenText

    init(stop: Stop, number: Int, tourID: String, isWalk: Bool, pictures: Namespace.ID, lockedIn: Tour? = nil, goInside: @escaping (DetailTour) -> Void) {
        (self.stop, self.number, self.tourID, self.isWalk, self.pictures, self.lockedIn, self.goInside) = (stop, number, tourID, isWalk, pictures, lockedIn, goInside)
        text = SpokenText(stop.text)
    }

    private var isPlaying: Bool { audio.stopID == stop.id && audio.isPlaying }
    private var word: Int? { audio.stopID == stop.id ? audio.word : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // The number is centered on the capitals of the title's first line, however many lines follow.
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    StopBadge(number: number, size: 38)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + UIFont.heading(.page).capHeight / 2 }
                    Text(stop.title).heading(.page)
                }
                if isWalk || !stop.directions.isEmpty {
                    // How to get here, and the way there in Maps.
                    Label {
                        VStack(alignment: .leading, spacing: 8) {
                            if !stop.directions.isEmpty { Text(stop.directions).note() }
                            if isWalk {
                                Button { openDirections() } label: {
                                    HStack(spacing: 5) { Text("Directions"); Image(systemName: "arrow.up.forward").imageScale(.small).accessibilityHidden(true) }
                                        .font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                                        .padding(.vertical, 10).contentShape(.rect).padding(.vertical, -10) // easier to tap than it looks
                                }
                                .buttonStyle(PressStyle())
                            }
                        }
                    } icon: { Image(systemName: "figure.walk").note().foregroundStyle(.tint) }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.tint.opacity(0.13), in: .rect(cornerRadius: 16))
                }
                if let lockedIn {
                    VStack(spacing: 14) {
                        Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.tint)
                        Text("This stop is in the full tour.").font(.headline)
                        BuyTourButton(tour: lockedIn, color: lockedIn.ticket)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else if audio.stopID == stop.id, audio.canFollow {
                    FollowText(text: text, word: word) { word in
                        follows = true
                        audio.play(fromWord: word)
                    } lineMoved: { line = $0; follow() } after: { inline($0) }
                } else { Prose(text: stop.text, after: inline) }
                if text.paragraphs.isEmpty { inline(1) }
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

    private func openDirections() {
        let item = MKMapItem(location: CLLocation(latitude: stop.lat, longitude: stop.lng), address: nil)
        item.name = stop.title
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    /// The photos shown after one of the text's paragraphs, laid out the way the stop asks.
    private func inline(_ paragraph: Int) -> AnyView {
        let photos = stop.photos(after: paragraph, of: text.paragraphs.count)
        return AnyView(Group {
            if !photos.isEmpty { PhotoGallery(photos: photos, layout: stop.layout, subject: stop.title, tourID: tourID).padding(.vertical, 6) }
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
            let tour = store.shown(detail.id), color = TicketColor.of(detail.id, accent: tour?.accentColor)
            HStack(spacing: 0) {
                TicketArt(tour: tour, color: color, progress: store.progress(in: detail.id), size: CGSize(width: 112, height: 124), detail: .small)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Go deeper").font(.subheadline).opacity(0.85)
                    Text(detail.title).heading(.card).lineLimit(3)
                    Text("\(detail.stopCount) stops").font(.subheadline).opacity(0.85)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 8))
                Image(systemName: "chevron.forward").font(.footnote.bold()).padding(.trailing, 18)
            }
            .foregroundStyle(color.ink.color)
            .frame(minHeight: 124)
            .background(color.paper.color)
            .clipShape(.rect(cornerRadius: 20))
            .contentShape(.rect)
            .opens(door, in: pictures, corner: 20)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Go deeper: \(detail.title), \(detail.stopCount) stops")
        .accessibilityAddTraits(.isButton)
    }
}

private struct PlayerBar: View {
    @Environment(AudioGuide.self) private var audio
    let color: TicketColor
    let index: Int
    let count: Int
    let inside: DetailTour?
    /// Whether the page has a voice to play, rather than being a tour's page.
    let listens: Bool
    let pictures: Namespace.ID
    let goInside: (DetailTour) -> Void
    let go: (Int) -> Void
    @State private var dragging: Double?

    /// How tall the part below the tear is.
    @State private var stub = 0.0

    var body: some View {
        let ink = color.ink.color
        VStack(spacing: 0) {
            if listens { VStack(spacing: 8) {
                if let inside {
                    Button { goInside(inside) } label: {
                        Text("Go deeper · \(inside.stopCount) stops").font(.subheadline.weight(.semibold)).lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(ink.opacity(0.13), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(PressStyle())
                    .opens("button", in: pictures, corner: 20)
                    .accessibilityHint(inside.title)
                }
                if audio.tracks.count > 1 {
                    Menu {
                        ForEach(Array(audio.tracks.enumerated()), id: \.offset) { i, track in Button(track.title) { audio.play(track: i) } }
                    } label: {
                        Label(audio.tracks[audio.index].title, systemImage: "chevron.up.chevron.down").font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                }
                if audio.tracks.isEmpty { Text("This stop has no voice note, and the app’s guide only speaks English.").note() }
                if audio.failed { Label("This voice note couldn’t be played.", systemImage: "exclamationmark.triangle.fill").note() }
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
                        Text(speed(audio.rate)).font(.caption.weight(.semibold))
                            .padding(.horizontal, 9).padding(.vertical, 5).background(ink.opacity(0.13), in: .capsule)
                    }
                    .accessibilityLabel("Playback speed")
                    .accessibilityValue(speed(audio.rate))
                }
                .font(.caption).monospacedDigit()
            }
            .padding(EdgeInsets(top: 14, leading: 20, bottom: 10, trailing: 20)) }
            HStack(spacing: 44) {
                Button("Previous stop", systemImage: "backward.end.fill") { go(-1) }.disabled(index == 0).opacity(index == 0 ? 0.35 : 1)
                Button { audio.toggle() } label: {
                    ZStack {
                        Circle().fill(ink)
                        if audio.isPreparing { ProgressView().tint(color.paper.color) } else {
                            Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill").font(.title2).foregroundStyle(color.paper.color)
                        }
                    }
                    .frame(width: 60, height: 60)
                }
                .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")
                .disabled(audio.tracks.isEmpty)
                .opacity(listens ? 1 : 0).accessibilityHidden(!listens)
                Button("Next stop", systemImage: "forward.end.fill") { go(1) }.disabled(index == count - 1).opacity(index == count - 1 ? 0.35 : 1)
            }
            .labelStyle(.iconOnly).font(.title2)
            .buttonStyle(PressStyle())
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) { if listens { Perforation().foregroundStyle(color.line.color).padding(.horizontal, 20).offset(y: -1) } }
            .onGeometryChange(for: Double.self) { $0.size.height } action: { stub = $0 }
        }
        .foregroundStyle(ink)
        .tint(ink)
        .background(color.paper.color)
        .clipShape(TicketShape(corner: 26, notch: 9, stub: stub))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
        .padding(.horizontal, 12)
    }
}
