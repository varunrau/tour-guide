import MapKit
import SwiftUI

/// A tour being taken, one stop at a time. The extras at a stop open over it, as part of the same tour.
struct StopPager: View {
    @Environment(Store.self) private var store
    @Environment(AudioGuide.self) private var audio
    let tour: Tour
    /// The stop to open on.
    private let start: String
    /// Tells the screen underneath which stop this would close to.
    private let moved: (String) -> Void
    /// The extras that are open, and any opened from those.
    @State private var path: [Closer] = []
    /// Whether to go on to the next stop once the extras have closed.
    @State private var carriesOn = false
    @Namespace private var pictures

    init(tour: Tour, startingAt id: String, moved: @escaping (String) -> Void) {
        (self.tour, start, self.moved) = (tour, id, moved)
    }

    var body: some View {
        NavigationStack(path: $path) {
            StopWalk(tour: tour, outer: tour, closer: nil, startingAt: start, path: $path, carriesOn: $carriesOn, pictures: pictures, moved: moved)
                .navigationDestination(for: Closer.self) { closer in
                    ExtrasScreen(closer: closer, outer: tour, path: $path, carriesOn: $carriesOn, pictures: pictures)
                        .navigationTransition(.zoom(sourceID: closer.door, in: pictures))
                }
        }
        // The photo viewer's clear background would otherwise apply to this screen too.
        .background(Color.paper, ignoresSafeAreaEdges: .all)
        .presentationBackground(Color.paper)
        .interactiveDismissDisabled(audio.isPlaying) // pulling down by accident would stop the voice
        .onAppear { store.startTouring() }
        .onDisappear {
            store.stopTouring()
            audio.onSkip = nil
            audio.unload()
        }
    }
}

/// Swipe between stops while the player stays put at the bottom. On a wide screen the words keep to a readable column.
/// Extras look and work the same, in the colours of the tour they belong to.
struct StopWalk: View {
    @Environment(Store.self) private var store
    @Environment(AudioGuide.self) private var audio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    let tour: Tour
    /// The tour being taken, which is this one unless these are its extras.
    let outer: Tour
    /// Where these extras were opened from.
    let closer: Closer?
    @Binding var path: [Closer]
    @Binding var carriesOn: Bool
    let pictures: Namespace.ID
    @State private var current: String
    @State private var leftOffAt = 0.0
    @State private var showsMap = false
    /// Room for controls at the sides: an iPhone Duo's outer screen, or a phone on its side.
    @State private var sides = EdgeInsets()
    private let moved: (String) -> Void

    init(tour: Tour, outer: Tour, closer: Closer?, startingAt id: String, path: Binding<[Closer]>, carriesOn: Binding<Bool>, pictures: Namespace.ID, moved: @escaping (String) -> Void = { _ in }) {
        (self.tour, self.outer, self.closer, self.pictures, self.moved) = (tour, outer, closer, pictures, moved)
        (_path, _carriesOn, _current) = (path, carriesOn, State(initialValue: id))
    }

    private var color: TicketColor { outer.ticket }
    private var index: Int { tour.stops.firstIndex { $0.id == current } ?? 0 }
    private var stop: Stop { tour.stops[index] }
    /// Whether nothing is open over this.
    private var isFront: Bool { path.last == closer }

    var body: some View {
        Group { if width == .regular { spread } else { pages } }
            .tint(Color(outer.accent)) // not the toolbar
            .navigationTitle(closer == nil ? Text("Stop \(index + 1) of \(tour.stops.count)") : Text("Extra \(index + 1) of \(tour.stops.count)"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(closer != nil)
            .toolbar {
                if let closer {
                    // Says where it goes, so nobody wonders whether they've left their tour.
                    ToolbarItem(placement: .topBarLeading) {
                        Button { path.removeLast() } label: {
                            HStack(spacing: 5) { Image(systemName: "chevron.backward").fontWeight(.semibold); closer.back.fontWeight(.semibold) }.fixedSize()
                        }
                        .tint(Color.ink)
                        .accessibilityLabel(closer.backLabel)
                    }
                    if tour.mapImage != nil || !tour.isInOnePlace {
                        ToolbarItem(placement: .topBarTrailing) { Button("Open map", systemImage: "map") { audio.pause(); showsMap = true }.tint(Color.ink) }
                    }
                } else { CloseButton { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { ShareLink(item: tour.shareUrl.appending(path: stop.id), subject: Text(stop.title)) }
            }
            .background(Color.paper, ignoresSafeAreaEdges: .all)
            // The page's own colour behind the title and all the way up, so nothing scrolls into view above it.
            // The toolbar's own background stops short of the top on an iPhone Duo.
            .overlay(alignment: .top) { Color.clear.frame(height: 0).background(Color.paper, ignoresSafeAreaEdges: [.top, .horizontal]).accessibilityHidden(true) }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .fullScreenCover(isPresented: $showsMap) { ExtrasMap(tour: tour, color: color) { id in current = id } }
            .onChange(of: current, initial: true) { old, new in
                audio.prepare(stop: stop, tour: tour, store: store)
                store.heard(new, in: tour.id)
                if old != new { moved(new) } else if closer != nil { audio.play() } // extras begin as soon as they're asked for
                if isFront { takeSkips() }
            }
            .onChange(of: isFront) { _, isFront in
                guard isFront else { return }
                if carriesOn {
                    carriesOn = false
                    go(1)
                } else {
                    // The extras used the player. Carry on from where this one was.
                    audio.prepare(stop: stop, tour: tour, store: store, at: leftOffAt)
                }
                takeSkips()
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
        .scrollEdgeEffectHidden(true) // it would lighten a band above the page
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

    private func page(_ stop: Stop, number: Int) -> some View {
        StopPage(stop: stop, number: closer == nil ? number : nil, tourID: tour.id, isWalk: !tour.isInOnePlace, outer: outer, pictures: pictures, lockedIn: stop.locked == true ? tour : nil) { extra in
            lookCloser(at: stop, number: number, extra: extra, from: extra ?? stop.id)
        }
    }

    private var player: some View {
        PlayerBar(color: color, index: index, count: tour.stops.count, pictures: pictures, go: go) {
            if let closer, index == tour.stops.count - 1 {
                // The last extra leads back into the tour.
                Button {
                    carriesOn = closer.next != nil
                    path.removeLast()
                } label: { (closer.next.map { Text("Continue to stop \($0)") } ?? closer.backLabel).playerAction(color, isMain: true) }
            } else if let extras = stop.extras {
                Button { lookCloser(at: stop, number: index + 1, extra: nil, from: Closer.button) } label: { Text("Look closer · \(extras.stopCount) extras").playerAction(color) }
                    .opens(Closer.button, in: pictures, corner: .card)
            }
        }
    }

    /// AirPods' double tap, and next on the lock screen, go on to the next stop; triple tap goes back.
    private func takeSkips() {
        audio.onSkip = { step in go(step); audio.play() }
        audio.allowSkips(next: index + 1 < tour.stops.count, previous: index > 0)
    }

    /// Opens a stop's extras, at one of them or where they were left.
    private func lookCloser(at stop: Stop, number: Int, extra: String?, from door: String) {
        guard let detail = stop.extras, isFront else { return }
        leftOffAt = audio.stopID == stop.id ? audio.elapsed : 0
        audio.pause()
        // Only a stop of the tour itself has a next stop to name.
        let next = closer == nil && index + 1 < tour.stops.count ? index + 2 : nil
        path.append(Closer(tour: detail.id, start: extra, door: door, number: number, isExtra: closer != nil, next: next))
    }

    private func go(_ step: Int) {
        guard tour.stops.indices.contains(index + step) else { return }
        let stop = tour.stops[index + step]
        // Prepare now rather than on the change callback, which waits for the screen to be on.
        audio.prepare(stop: stop, tour: tour, store: store)
        withAnimation { current = stop.id }
    }
}

private struct StopPage: View {
    @Environment(AudioGuide.self) private var audio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let stop: Stop
    /// Nil for an extra, as only the tour's own stops are numbered.
    let number: Int?
    let tourID: String
    /// Whether it's a walk to get here, rather than a few steps inside the same building.
    let isWalk: Bool
    /// The tour being taken, for the colours and language of the extras.
    let outer: Tour
    let pictures: Namespace.ID
    /// The tour to buy, when this stop is held back until then.
    var lockedIn: Tour?
    /// Opens the extras here, at one of them if it was picked.
    let lookCloser: (String?) -> Void
    @State private var position = ScrollPosition()
    @State private var height = 0.0
    /// Whether the page keeps the words being spoken in view. Scrolling by hand stops that.
    @State private var follows = true
    @State private var line: CGFloat?
    private let text: SpokenText

    init(stop: Stop, number: Int?, tourID: String, isWalk: Bool, outer: Tour, pictures: Namespace.ID, lockedIn: Tour? = nil, lookCloser: @escaping (String?) -> Void) {
        (self.stop, self.number, self.tourID, self.isWalk, self.outer, self.pictures, self.lockedIn, self.lookCloser) = (stop, number, tourID, isWalk, outer, pictures, lockedIn, lookCloser)
        text = SpokenText(stop.text)
    }

    private var isPlaying: Bool { audio.stopID == stop.id && audio.isPlaying }
    private var word: Int? { audio.stopID == stop.id ? audio.word : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // The number is centered on the capitals of the title's first line, however many lines follow.
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if let number {
                        StopBadge(number: number, size: 38)
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + UIFont.heading(.page).capHeight / 2 }
                    }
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
                        .background(Color.panel, in: .rect(cornerRadius: .card))
                }
                if let lockedIn {
                    VStack(spacing: 14) {
                        Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.tint)
                        Text("This stop is in the full tour.").font(.headline)
                        BuyTourButton(tour: lockedIn, color: outer.ticket)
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
                if let extras = stop.extras { ExtrasList(detail: extras, outer: outer, door: stop.id, pictures: pictures, open: lookCloser) }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, .side)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .coordinateSpace(.named("page"))
        }
        .scrollPosition($position)
        .scrollEdgeEffectHidden(true, for: .top)
        .onScrollGeometryChange(for: Double.self) { $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom } action: { height = $1 }
        .onScrollPhaseChange { _, phase in if phase == .interacting, isPlaying { follows = false } }
        .onChange(of: isPlaying) { if isPlaying { follows = true; follow() } }
        .overlay(alignment: .bottom) {
            if isPlaying, word != nil, !follows {
                Button { follows = true; follow() } label: {
                    Label("Follow along", systemImage: "text.line.first.and.arrowtriangle.forward").font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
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

private struct PlayerBar<Action: View>: View {
    @Environment(AudioGuide.self) private var audio
    let color: TicketColor
    let index: Int
    let count: Int
    let pictures: Namespace.ID
    let go: (Int) -> Void
    /// The one thing to do here besides listening, if there is one.
    @ViewBuilder let action: Action
    @State private var dragging: Double?

    /// How tall the part below the tear is.
    @State private var stub = 0.0

    var body: some View {
        let ink = color.ink.color
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                action.buttonStyle(PressStyle())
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
            .padding(EdgeInsets(top: 14, leading: 20, bottom: 10, trailing: 20))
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
                Button("Next stop", systemImage: "forward.end.fill") { go(1) }.disabled(index == count - 1).opacity(index == count - 1 ? 0.35 : 1)
            }
            .labelStyle(.iconOnly).font(.title2)
            .buttonStyle(PressStyle())
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) { Perforation().foregroundStyle(color.line.color).padding(.horizontal, 20).offset(y: -1) }
            .onGeometryChange(for: Double.self) { $0.size.height } action: { stub = $0 }
        }
        .foregroundStyle(ink)
        .tint(ink)
        .background(color.paper.color)
        .clipShape(TicketShape(corner: 26, notch: 9, stub: stub))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
        .padding(.horizontal, .side)
    }
}
