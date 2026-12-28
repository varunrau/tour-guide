import SwiftUI

struct LibraryView: View {
    @Environment(Store.self) private var store
    @State private var showAccount = false
    @State private var connecting = false
    /// The agents this account has connected, so + can ask one of them for a tour.
    @State private var agents: [Agent] = []
    @State private var asking: Agent?
    @AppStorage("agentCalloutDismissed") private var calloutDismissed = false
    /// Only once the agent keys have been looked up, so the card doesn't flash for someone with an agent.
    @State private var agentsChecked = false
    @State private var enteringLink = false
    @State private var link = ""
    @State private var deleting: Listing?
    @State private var failure: String?
    /// The library as a map of every stop rather than a grid of tours. Remembered between launches.
    @AppStorage("libraryShowsMap") private var showsMap = false
    @Namespace private var pictures
    @State private var place: Place?

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.path) {
            Group {
                if store.shelf.isEmpty { empty } else if showsMap { LibraryMap().ignoresSafeArea(edges: .bottom) } else { list }
            }
            .navigationTitle("Tours")
            .navigationDestination(for: String.self) { TourView(id: $0).navigationTransition(.zoom(sourceID: $0, in: pictures)) }
            .navigationDestination(item: $place) { PlaceView(place: $0, name: placeName($0)) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Account", systemImage: "person.crop.circle") { showAccount = true }
                }
                .matchedTransitionSource(id: "account", in: pictures)
                if !store.shelf.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(showsMap ? "Show as List" : "Show on Map", systemImage: showsMap ? "square.grid.2x2" : "map") {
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

    private var list: some View {
        ScrollView {
            if agentsChecked && agents.isEmpty && !calloutDismissed {
                AgentCallout(setUp: connect) { withAnimation { calloutDismissed = true } }
                    .padding(.horizontal, 20).padding(.top, 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
            Today(place: $place).padding(.top, 8)
            Text("All tours").font(.heading(.title2))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 32)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 20)], spacing: 20) {
                ForEach(store.shelf) { listing in
                    NavigationLink(value: listing.id) { TourCard(listing: listing).opens(listing.id, in: pictures, corner: 28) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            ShareLink(item: listing.shareUrl)
                            if listing.isOwner {
                                Button("Delete Tour", systemImage: "trash", role: .destructive) { deleting = listing }
                            } else {
                                Button("Remove from Library", systemImage: "minus.circle", role: .destructive) { remove(listing) }
                            }
                        }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .refreshable {
            do { try await store.refresh() } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No tours yet", systemImage: "headphones")
        } description: {
            Text("Ask your AI agent to make a tour of anywhere, or open a link someone shared with you.")
        } actions: {
            if let agent = agents.first {
                Button("Ask \(agent.called) for a Tour") { asking = agent }.buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                Button("Connect an Agent") { connect() }.buttonStyle(.borderedProminent).controlSize(.large)
            }
            Button("Try a Sample Tour") { store.path = [API.sampleTourID] }.controlSize(.large)
        }
    }

    private func placeName(_ place: Place) -> String {
        (UserDefaults.standard.dictionary(forKey: "placeNames") as? [String: String])?[place.id] ?? place.main.place.components(separatedBy: ",").first ?? place.main.title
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

private struct TourCard: View {
    @Environment(Store.self) private var store
    let listing: Listing

    var body: some View {
        MediaImage(url: store.coverURL(for: listing), maxPixels: 1200, shape: .ratio(1))
            .overlay { if listing.coverMediaId == nil { Color.accentColor.overlay { Image(systemName: "map").font(.largeTitle).foregroundStyle(.white) } } }
            .overlay { PhotoScrim() }
            .overlay(alignment: .topTrailing) { DownloadBadge(id: listing.id).padding(14) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(listing.title).font(.heading(.title2))
                    Group { if listing.place.isEmpty { Text("\(listing.stopCount) stops") } else { Text("\(listing.place) · \(listing.stopCount) stops") } }
                        .font(.subheadline).opacity(0.85)
                }
                .multilineTextAlignment(.leading)
                .foregroundStyle(.white)
                .padding(20)
            }
            .clipShape(.rect(cornerRadius: 28))
        .contentShape(.rect)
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
        .glassEffect(.clear, in: .circle)
        .opacity(store.downloads[id] == nil && store.downloaded[id] == nil ? 0 : 1)
        .animation(.snappy, value: store.downloaded[id] != nil)
    }
}

/// An invitation being looked at, for presenting it.
private struct Claim: Identifiable { let id: String }
