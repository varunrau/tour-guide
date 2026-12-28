import SwiftUI

/// The agents people use, each with its own way of adding Tour Guide.
enum Agent: String, CaseIterable, Identifiable {
    case claude, chatGPT, claudeCode, codex, other
    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .other: String(localized: "Another agent")
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .claude: "App or claude.ai"
        case .chatGPT: "chatgpt.com"
        case .claudeCode, .codex: "On your computer"
        case .other: "Anything that uses MCP"
        }
    }

    var symbol: String {
        switch self {
        case .claude, .chatGPT: "bubble.left.and.text.bubble.right"
        case .claudeCode, .codex: "terminal"
        case .other: "sparkles"
        }
    }

    static let address = "\(API.origin.absoluteString)/mcp"

    /// What to copy first: the address, or a command that adds it.
    var setup: String {
        switch self {
        case .claudeCode: "claude mcp add --transport http tour-guide \(Self.address)"
        case .codex: "codex mcp add tour-guide --url \(Self.address)"
        default: Self.address
        }
    }

    var isCommand: Bool { self == .claudeCode || self == .codex }

    /// Where the address or command goes, and how to start signing in.
    var instructions: LocalizedStringKey {
        switch self {
        case .claude: "In Claude, open **Settings › Connectors**, choose **Add custom connector**, name it Tour Guide, paste the address and choose **Connect**."
        case .chatGPT: "On chatgpt.com, open **Settings › Apps & Connectors**. Under **Advanced**, turn on developer mode. Then choose **Create**, name it Tour Guide, paste the address and pick **OAuth**."
        case .claudeCode: "Run it in a terminal. Then, in Claude Code, type **/mcp**, pick tour-guide and choose **Authenticate**."
        case .codex: "Run it in a terminal, then run **codex mcp login tour-guide**."
        case .other: "Add it to your agent as an MCP server. When it asks you to sign in, a Tour Guide page opens."
        }
    }
}

/// Connecting an agent: pick yours, follow its steps, then type the code this phone shows into the page it opens.
struct ConnectFlow: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Agent] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(Agent.allCases) { agent in
                        NavigationLink(value: agent) {
                            HStack(spacing: 14) {
                                Image(systemName: agent.symbol)
                                    .font(.title3)
                                    .foregroundStyle(.tint)
                                    .frame(width: 40, height: 40)
                                    .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(agent.name).font(.body.weight(.semibold))
                                    Text(agent.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Which AI do you use?").font(.heading(.largeTitle)).foregroundStyle(.primary)
                        Text("Your AI writes the tours. Pick it to see how to give it access. There’s no key to copy.")
                            .font(.body).foregroundStyle(.secondary)
                    }
                    .textCase(nil)
                    .padding(.bottom, 12)
                } footer: {
                    Text("You approve each agent with a code from this phone, and you can turn any of them off in Account.")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
            .navigationDestination(for: Agent.self) { AgentSteps(agent: $0) { dismiss() } }
        }
    }
}

/// One agent's steps, with the code to type. Watches for the agent to sign in, then says so.
private struct AgentSteps: View {
    @Environment(Store.self) private var store
    let agent: Agent
    let done: () -> Void
    @State private var pairing: Pairing?
    @State private var connected: String?
    @State private var failure: String?
    @State private var copied = false
    @State private var newKey: NewAgentKey?

    var body: some View {
        Group {
            if let connected { Connected(agent: connected, done: done) } else { steps }
        }
        .animation(.smooth, value: connected)
        .task { await watch() }
        .sensoryFeedback(.success, trigger: connected)
        .sheet(item: $newKey) { ConnectView(key: $0) }
    }

    private var steps: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Add Tour Guide to \(agent == .other ? String(localized: "your agent") : agent.name)").font(.heading(.title))
                    Text("You only do this once. Then ask for a tour of anywhere, and it appears in your library.").foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                step(1, agent.isCommand ? "Copy this command" : "Copy the address")
                Text(agent.setup).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = agent.setup
                    withAnimation { copied = true }
                } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
            } footer: {
                if !agent.isCommand { Text("It’s the same for everyone, so it’s fine to share. The code below is what gives your agent access.") }
            }
            Section {
                step(2, agent.isCommand ? "Run it and sign in" : "Paste it into \(agent == .other ? String(localized: "your agent") : agent.name)")
                Text(agent.instructions)
            }
            Section {
                step(3, "Type this code on the page that opens")
                HStack {
                    Spacer()
                    if let pairing {
                        Text(pairing.code)
                            .font(.system(size: 40, weight: .bold, design: .monospaced))
                            .tracking(6)
                            .textSelection(.enabled)
                            .contentTransition(.numericText())
                            .accessibilityLabel(pairing.code.map(String.init).joined(separator: " "))
                    } else { ProgressView().frame(height: 48) }
                    Spacer()
                }
                .padding(.vertical, 8)
                Label("Waiting for \(agent == .other ? String(localized: "your agent") : agent.name)…", systemImage: "hourglass")
                    .foregroundStyle(.secondary)
                    .symbolEffect(.pulse, options: .repeating)
            } footer: {
                if let failure { Text(failure).foregroundStyle(.red) } else { Text("The code changes every 10 minutes and works once.") }
            }
            if agent == .other {
                Section {
                    Button("My Agent Needs a Key Instead") { makeKey() }
                } footer: { Text("For agents that can’t sign in to MCP servers. You’ll get a key to paste into it.") }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color.accentColor, in: .circle)
            Text(title).font(.headline)
        }
    }

    /// Shows a code, swaps it for a fresh one before it runs out, and stops once an agent has used it.
    private func watch() async {
        while !Task.isCancelled && connected == nil {
            do {
                if pairing == nil || Date.now.timeIntervalSince1970 * 1000 > pairing!.expiresAt - 15_000 {
                    let fresh = try await store.api.startPairing()
                    withAnimation { pairing = fresh }
                }
                failure = nil
                if let pairing {
                    let status = try await store.api.pairingStatus(pairing.id)
                    if status.status == "connected" { connected = status.agent ?? agent.name; return }
                    if status.status == "expired" { self.pairing = nil; continue }
                }
            } catch is CancellationError { return } catch {
                failure = error.localizedDescription
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func makeKey() {
        Task {
            do { newKey = try await store.api.createAgentKey(label: String(localized: "Agent added \(Date.now.formatted(date: .abbreviated, time: .shortened))")) }
            catch { failure = error.localizedDescription }
        }
    }
}

/// Once the agent has signed in: what to ask it.
private struct Connected: View {
    let agent: String
    let done: () -> Void

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
                        .symbolEffect(.bounce, value: agent)
                    Text("\(agent) is connected").font(.heading(.largeTitle))
                    Text("Ask it for a tour of anywhere. It appears in your library once it’s written.").foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section("Try asking") {
                Text("“Make me a Tour Guide tour of the Brooklyn Botanic Garden.”")
                Text("“Add a stop to my food tour for the best bagel nearby.”")
                Text("“Translate my newest tour into Spanish.”")
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done", action: done).fontWeight(.semibold) } }
    }
}
