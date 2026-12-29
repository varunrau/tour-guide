import CoreLocation
import SwiftUI

struct LibraryView: View {
    @Environment(Store.self) private var store
    @State private var showAccount = false
    @State private var connecting = false
    /// The agents this account has connected, so + can ask one of them for a tour.
    @State private var agents: [Agent] = []
    @State private var asking: Agent?
    /// Only once the agent keys have been looked up, so the offer doesn't flash for someone with an agent.
    @State private var agentsChecked = false
    @State private var enteringLink = false
    @State private var link = ""
    @State private var deleting: Listing?
    @State private var failure: String?
    /// The library as a map of every stop rather than a row of tickets. Remembered between launches.
    @AppStorage("libraryShowsMap") private var showsMap = false
    @Namespace private var pictures
    @State private var showsAll = false
    @State private var whereabouts = Whereabouts()
    @State private var ideas: [Idea] = []
    /// The ticket in front.
    @State private var current: String?

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.path) {
            Group {
                if showsMap && !store.shelf.isEmpty { LibraryMap().ignoresSafeArea(edges: .bottom) } else { tickets }
            }
            .navigationTitle("Tours")
            .toolbar(removing: .title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { TourView(id: $0).id($0).navigationTransition(.zoom(sourceID: showsAll ? AllTours.door($0) : $0, in: pictures)) }
            .navigationDestination(isPresented: $showsAll) { AllTours(listings: ordered, pictures: pictures, menu: menu) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Account", systemImage: "person.crop.circle") { showAccount = true }
                }
                .matchedTransitionSource(id: "account", in: pictures)
                if !store.shelf.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(showsMap ? "Show as Tickets" : "Show on Map", systemImage: showsMap ? "ticket" : "map") {
                            withAnimation { showsMap.toggle() }
                        }
                        .contentTransition(.symbolEffect(.replace))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Add a tour", systemImage: "plus") {
                        Button("Open a shared link", systemImage: "link") { enteringLink = true }
                        if agents.isEmpty {
                            Button("Create with an AI agent", systemImage: "sparkles") { connect() }
                        } else {
                            Section("Make a tour with") {
                                ForEach(agents) { agent in
                                    Button(agent == .other ? String(localized: "Your agent") : agent.name, systemImage: agent.symbol) { asking = agent }
                                }
                            }
                            Button("Connect Another Agent", systemImage: "plus.circle") { connect() }
                        }
                    }
                }
            }
            .sheet(isPresented: $connecting, onDismiss: { Task { await loadAgents() } }) { ConnectFlow() }
            .sheet(item: $asking) { AskAgent(agent: $0) }
            .task(id: store.isSignedIn) { await loadAgents() }
            .sheet(isPresented: $showAccount) { AccountView().navigationTransition(.zoom(sourceID: "account", in: pictures)) }
            .sheet(item: Binding { store.claiming.map(Claim.init) } set: { store.claiming = $0?.id }) { ClaimView(code: $0.id) }
            .alert("Open a shared link", isPresented: $enteringLink) {
                TextField("https://\(API.host)/t/…", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Open") {
                    let opened = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)).map(store.open) ?? false
                    if !opened { failure = String(localized: "That isn’t a tour link. It should look like https://\(API.host)/t/…") }
                    link = ""
                }
                Button("Cancel", role: .cancel) { link = "" }
            }
            .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible, presenting: deleting) { listing in
                Button("Delete Tour", role: .destructive) { remove(listing) }
            } message: { _ in Text("It will be deleted for everyone, and its link will stop working.") }
            .failureAlert("That didn’t work", message: $failure)
            .task(id: store.isSignedIn) {
                try? await store.refresh()
                store.isLoaded = true
            }
        }
    }

    private var tickets: some View {
        TicketRow(listings: ordered, distances: distances, agents: agents, needsAgent: agentsChecked && agents.isEmpty, ideas: ideas, pictures: pictures,
                  menu: menu, connect: connect, ask: { asking = $0 }, showAll: { showsAll = true }, current: $current)
            .onAppear {
                if store.path.isEmpty, !store.shelf.isEmpty { whereabouts.start() }
                if current == nil { current = resume }
            }
            // Asks for your location on the home screen, not over the first tour you open.
            .onChange(of: store.path.isEmpty) { if store.path.isEmpty, !store.shelf.isEmpty { whereabouts.start() } }
            .onChange(of: store.shelf.isEmpty) { if store.path.isEmpty, !store.shelf.isEmpty { whereabouts.start() } }
            // One tour nearer than another, or a new one, shouldn't take the ticket you're looking at away.
            .onChange(of: ordered.map(\.id)) { old, new in
                if let added = new.first(where: { !old.contains($0) }), store.isLoaded, new.count == old.count + 1 { current = added } else if current == nil || !new.contains(current!) { current = resume ?? new.first }
            }
            .task(id: whereabouts.location.map { "\(($0.coordinate.latitude * 100).rounded()),\(($0.coordinate.longitude * 100).rounded())" }) {
                if let location = whereabouts.location { ideas = await Idea.near(location, avoiding: Array(store.tours.values)) }
            }
    }

    /// How far each tour is, from its nearest stop, or from the one to carry on from.
    private var distances: [String: Double] {
        guard let here = whereabouts.location else { return [:] }
        return store.shelf.reduce(into: [:]) { found, listing in
            guard let tour = store.tours[listing.id], !tour.stops.isEmpty else { return }
            let stops = if case .at(let i) = store.progress(in: tour.id) { [tour.stops[i]] } else { tour.stops }
            found[tour.id] = stops.map { CLLocation(latitude: $0.lat, longitude: $0.lng).distance(from: here) }.min()
        }
    }

    /// Nearest first, once it's known where you are.
    private var ordered: [Listing] {
        let distances = distances
        guard !distances.isEmpty else { return store.shelf }
        return store.shelf.enumerated().sorted {
            (distances[$0.element.id] ?? .infinity, $0.offset) < (distances[$1.element.id] ?? .infinity, $1.offset)
        }.map(\.element)
    }

    /// The tour listened to last, unless it's finished.
    private var resume: String? {
        let shelf = Set(store.shelf.map(\.id))
        guard let last = store.leftOff.filter({ shelf.contains($0.key) }).max(by: { $0.value.at < $1.value.at })?.key else { return nil }
        if case .at = store.progress(in: last) { return last }
        return nil
    }

    private func menu(_ listing: Listing) -> TicketMenu {
        TicketMenu(listing: listing) { deleting = listing } remove: { remove(listing) }
    }

    private func loadAgents() async {
        guard store.isSignedIn else { agents = []; agentsChecked = true; return }
        if let keys = try? await store.api.agentKeys() { agents = Agent.connected(keys); agentsChecked = true }
    }

    /// Signing in comes first, in Account.
    private func connect() { if store.isSignedIn { connecting = true } else { showAccount = true } }

    private func remove(_ listing: Listing) {
        Task { do { try await store.remove(listing) } catch { failure = error.localizedDescription } }
    }
}

/// Whether a tour is on the phone: a ring that fills as it downloads, then a mark once it's saved.
struct DownloadBadge: View {
    @Environment(Store.self) private var store
    let id: String

    var body: some View {
        Group {
            if let progress = store.downloads[id] {
                ZStack {
                    Circle().stroke(.white.opacity(0.35), lineWidth: 2.5)
                    Circle().trim(from: 0, to: max(0.03, progress))
                        .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear, value: progress)
                    Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold))
                }
                .frame(width: 22, height: 22)
                .accessibilityElement()
                .accessibilityLabel("Downloading, \(progress.formatted(.percent.precision(.fractionLength(0))))")
            } else if store.downloaded[id] != nil {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 22))
                    .accessibilityLabel("Available offline")
            }
        }
        .foregroundStyle(.white)
        .padding(7)
        .background(.black.opacity(0.35), in: .circle)
        .opacity(store.downloads[id] == nil && store.downloaded[id] == nil ? 0 : 1)
        .animation(.snappy, value: store.downloaded[id] != nil)
    }
}

/// An invitation being looked at, for presenting it.
private struct Claim: Identifiable { let id: String }
