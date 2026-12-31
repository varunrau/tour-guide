import MapKit
import SwiftUI

struct MapScreen: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let tour: Tour
    let basemap: Basemap?
    /// The colours to use, when it isn't the tour's own.
    var color: TicketColor?
    /// Goes to a stop on the screen underneath, instead of opening it here.
    var pick: ((String) -> Void)?
    @State private var selection: String?
    @State private var playing: TourView.StopSelection?
    @State private var location = LocationPermission()
    @State private var tracking = MKUserTrackingMode.none
    @State private var pitched = false
    /// The walk between the stops, along the streets, as on the ticket.
    @State private var walk: [[CGPoint]] = []
    /// The tour's own map image rather than the streets, when it has one.
    @State private var showsPlan = true
    @Namespace private var pictures

    private var ticket: TicketColor { color ?? tour.ticket }
    private var progress: TourProgress { store.progress(in: tour.id) }
    private var plan: Media? { showsPlan ? tour.mapImage : nil }

    var body: some View {
        NavigationStack {
            Group {
                if let plan {
                    ZoomablePhoto(url: store.url(for: plan, in: tour.id), label: String(localized: "Map of \(tour.title)"), zoomed: .constant(false)) { _ in
                        PlanPins(stops: tour.stops, color: ticket, progress: progress, selection: selection) { id in withAnimation { selection = id } }
                    }
                } else {
                    StreetMap(stops: tour.stops, basemap: store.isOnline ? nil : basemap, color: ticket, walk: walk, progress: progress, showsUser: location.granted, tracking: $tracking, pitched: $pitched, selection: $selection)
                        .id(store.isOnline) // the saved streets reach less far, so the map starts again
                        .ignoresSafeArea()
                        .task { if let map = await Posters.shared.map(for: tour, in: store.folderURL(tour.id), mayFetch: store.canDownload) { walk = map.walk(through: tour.stops) } }
                        .onAppear { location.request() } // a map image can't show where you are
                }
            }
            .background(Color.paper, ignoresSafeAreaEdges: .all)
            .safeAreaInset(edge: .bottom) { if selection != nil { StopCards(tour: tour, color: ticket, selection: $selection, pictures: pictures) { id in
                if let pick { pick(id); dismiss() } else { playing = .init(id: id) }
            } } }
            .tint(Color(tour.accent))
            .navigationTitle(tour.mapImage != nil && plan == nil ? "" : tour.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseButton { dismiss() }
                // The switch between plan and streets leaves no room for it.
                if tour.mapImage == nil {
                    // On a backing like the buttons' own, as the names of streets pass behind it.
                    ToolbarItem(placement: .principal) {
                        Text(tour.title).font(.headline).foregroundStyle(Color.ink).lineLimit(1)
                            .padding(.horizontal, 16).frame(height: 44).glassEffect()
                    }
                }
                // In the toolbar rather than on the map, so it sits with Close: beside it on most phones,
                // and under it on an iPhone Duo, where the toolbar runs down the side.
                if plan == nil {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        locationButton
                        // As in Maps: tilts the map so buildings stand up.
                        Button(pitched ? "Show flat map" : "Show in 3D", systemImage: pitched ? "view.2d" : "view.3d") { withAnimation { pitched.toggle() } }
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                // A tour with its own map can still cover several streets, as at a palace and its gardens.
                if tour.mapImage != nil, !tour.isInOnePlace {
                    ToolbarItem(placement: .topBarTrailing) {
                        Picker("Map", selection: $showsPlan) { Text("Plan").tag(true); Text("Streets").tag(false) }
                            .pickerStyle(.segmented).fixedSize()
                    }
                }
            }
            .fullScreenCover(item: $playing) { playing in
                StopPager(tour: tour, startingAt: playing.id) { selection = $0 }
                    .navigationTransition(.zoom(sourceID: "card", in: pictures))
            }
        }
    }

    /// Like Maps: off, then following you, then turning with you as well.
    private var locationButton: some View {
        let (label, icon): (LocalizedStringKey, String) = switch tracking {
        case .follow: ("Follow with heading", "location.fill")
        case .followWithHeading: ("Stop following", "location.north.line.fill")
        default: ("Show my location", "location")
        }
        return Button(label, systemImage: icon) {
            if !location.granted { location.request() }
            tracking = switch tracking { case .none: .follow; case .follow: .followWithHeading; default: .none }
        }
        .contentTransition(.symbolEffect(.replace))
    }
}

/// A card for each stop, side by side: swiping to one picks its pin, and picking a pin brings its card.
private struct StopCards: View {
    let tour: Tour
    let color: TicketColor
    @Binding var selection: String?
    let pictures: Namespace.ID
    let open: (String) -> Void
    /// The card in view. Set once the cards are on screen, as they ignore where they're told to start.
    @State private var shown: String?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(Array(tour.stops.enumerated()), id: \.element.id) { i, stop in
                    let card = card(stop, number: i + 1).containerRelativeFrame(.horizontal)
                    if stop.id == selection { card.opens("card", in: pictures, corner: 20) } else { card }
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: Binding { shown } set: { if let id = $0 { shown = id; selection = id } })
        .task { shown = selection }
        .onChange(of: selection) { shown = selection }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, .side, for: .scrollContent)
        .scrollClipDisabled()
        .fixedSize(horizontal: false, vertical: true) // as tall as the cards, not the screen
    }

    private func card(_ stop: Stop, number: Int) -> some View {
        Button { open(stop.id) } label: {
            StopTicket(number: number, title: stop.title, detail: stop.directions.isEmpty ? String(localized: "Open this stop") : stop.directions, color: color, isEven: true)
        }
        .buttonStyle(PressStyle())
        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        .accessibilityLabel("Stop \(number), \(stop.title)")
    }
}

/// Numbered pins for the stops on a tour's own map image, which fills the space this is given. The one chosen is larger.
struct PlanPins: View {
    let stops: [Stop]
    let color: TicketColor
    let progress: TourProgress
    let selection: String?
    var size = 30.0
    var select: ((String) -> Void)?

    static func scale(_ mark: TourProgress.Mark, chosen: Bool) -> Double { chosen ? 1.35 : mark == .here ? 1.15 : 1 }

    var body: some View {
        GeometryReader { g in
            ForEach(Array(stops.enumerated()), id: \.element.id) { i, stop in
                if let point = stop.mapPoint {
                    let chosen = stop.id == selection, mark = progress.mark(i)
                    let badge = Text(i + 1, format: .number)
                        .font(.system(size: size * 0.47, weight: .heavy))
                        .foregroundStyle(mark.number(color).color)
                        .frame(width: size, height: size)
                        .background(mark.face(color).color, in: .circle)
                        .overlay { Circle().strokeBorder(color.line.color, lineWidth: size > 24 ? 2.5 : 1.5) }
                        .accessibilityHidden(true)
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .scaleEffect(Self.scale(mark, chosen: chosen))
                    Group {
                        if let select {
                            Button { select(stop.id) } label: { badge.frame(width: 44, height: 44).contentShape(.circle) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Stop \(i + 1), \(stop.title)")
                                .accessibilityAddTraits(chosen ? .isSelected : [])
                        } else { badge }
                    }
                    .position(x: point.x * g.size.width, y: point.y * g.size.height)
                    .zIndex(chosen ? 2 : mark == .here ? 1 : 0)
                }
            }
        }
        .animation(.snappy, value: selection)
    }
}

@Observable
final class LocationPermission: NSObject, CLLocationManagerDelegate {
    private(set) var granted = false
    private let manager = CLLocationManager()

    func request() {
        manager.delegate = self
        manager.requestWhenInUseAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let ok = [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
        Task { @MainActor in granted = ok }
    }
}
