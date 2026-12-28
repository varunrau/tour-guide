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
        case .claude: "sparkle"
        case .chatGPT: "bubble.left.and.bubble.right.fill"
        case .claudeCode: "chevron.left.forwardslash.chevron.right"
        case .codex: "terminal.fill"
        case .other: "puzzlepiece.extension.fill"
        }
    }

    /// A colour of its own for each, so the cards tell apart at a glance.
    var tint: Color {
        switch self {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .chatGPT: Color(red: 0.06, green: 0.55, blue: 0.45)
        case .claudeCode: Color(red: 0.55, green: 0.36, blue: 0.80)
        case .codex: Color(red: 0.20, green: 0.40, blue: 0.85)
        case .other: .accentColor
        }
    }

    /// Who to wait for, in a sentence.
    var called: String { self == .other ? String(localized: "your agent") : name }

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

    /// A page that opens the agent ready to add Tour Guide. Claude fills in its add-connector box from the link; ChatGPT can't, so it gets its plugins page and the address on the clipboard.
    var link: URL? {
        switch self {
        case .claude:
            var url = URLComponents(string: "https://claude.ai/customize/connectors")!
            url.queryItems = [.init(name: "modal", value: "add-custom-connector"), .init(name: "connectorName", value: "Tours"), .init(name: "connectorUrl", value: Self.address)]
            return url.url
        case .chatGPT: return URL(string: "https://chatgpt.com/plugins")
        default: return nil
        }
    }

    /// A new chat with this already typed in, where the agent offers one.
    func chat(_ text: String) -> URL? {
        let base: String
        switch self {
        case .claude: base = "https://claude.ai/new"
        case .chatGPT: base = "https://chatgpt.com/"
        default: return nil
        }
        var url = URLComponents(string: base)!
        url.queryItems = [.init(name: "q", value: text)]
        return url.url
    }

    /// What "Add to" puts on the clipboard, if anything: the command, the address, or a message for the agent to act on.
    var copies: String? {
        switch self {
        case .claude: nil
        case .chatGPT, .claudeCode, .codex: setup
        case .other: String(localized: "Add the Tour Guide MCP server at \(Self.address)")
        }
    }

    /// The one thing to do once "Add to" has done its part.
    var afterAdding: LocalizedStringKey {
        switch self {
        case .claude: "Choose **Add**, then **Connect**. Type the code below on the page that opens."
        case .chatGPT: "The address is copied. Choose **+**, then **Add custom MCP server**, paste it and pick **OAuth**."
        case .claudeCode: "The command is copied. Run it in a terminal, then type **/mcp** and choose **Authenticate**."
        case .codex: "The command is copied. Run it in a terminal, then run **codex mcp login tour-guide**."
        case .other: "A message is copied. Send it to your agent, and it asks you to sign in to Tour Guide."
        }
    }

    /// The long way round, for when "Add to" doesn't take.
    var manual: LocalizedStringKey {
        switch self {
        case .claude: "In Claude, open **Settings › Connectors**, choose **Add custom connector**, name it Tours, paste the address and choose **Connect**."
        case .chatGPT: "In ChatGPT, open **Settings › Apps & Connectors**, choose **Create**, name it Tours, paste the address and pick **OAuth**."
        case .claudeCode: "Run this in a terminal, then type **/mcp** in Claude Code and choose **Authenticate**."
        case .codex: "Run this in a terminal, then run **codex mcp login tour-guide**."
        case .other: "Add this address to your agent as an MCP server. When it asks you to sign in, a Tour Guide page opens."
        }
    }
}

/// Connecting an agent, the way Paper does it: one list, an "Add to" button for each agent, then the one step that's left.
struct ConnectFlow: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var path: [Agent] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    AgentStrip().frame(height: 132).clipShape(.rect(cornerRadius: 22))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Connect your agent").font(.heading(.largeTitle))
                        Text("Your agent researches a place and writes the tour, with photos and a map, straight into your library. It uses your own Claude or ChatGPT account.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(spacing: 0) {
                        ForEach(Agent.allCases) { agent in
                            HStack(spacing: 14) {
                                AgentBadge(agent: agent, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(agent.name).font(.headline)
                                    Text(agent.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Button(agent == .other ? String(localized: "Set Up") : String(localized: "Add to \(agent.name)")) { add(agent) }
                                    .font(.subheadline.weight(.semibold))
                                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                                    .fixedSize()
                            }
                            .padding(.vertical, 12).padding(.horizontal, 16)
                            if agent != Agent.allCases.last { Divider().padding(.leading, 74) }
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
                    Label("Each agent signs in with a code from this phone. Turn any of them off in Account.", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
            .navigationDestination(for: Agent.self) { AgentSteps(agent: $0) { dismiss() } }
        }
    }

    /// Does the one-click part, then shows what's left.
    private func add(_ agent: Agent) {
        if let text = agent.copies { UIPasteboard.general.string = text }
        if let link = agent.link { openURL(link) }
        path = [agent]
    }
}

/// The agents' icons in a row over a faint grid, the biggest in the middle.
struct AgentStrip: View {
    private let order: [Agent] = [.codex, .chatGPT, .claude, .claudeCode, .other]
    var body: some View {
        ZStack {
            Canvas { context, size in
                var grid = Path()
                for x in stride(from: 0, through: size.width, by: 30) { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)) }
                for y in stride(from: 0, through: size.height, by: 30) { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)) }
                context.stroke(grid, with: .color(.secondary.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            HStack(spacing: 12) {
                ForEach(order) { agent in
                    AgentBadge(agent: agent, size: agent == .claude ? 76 : 58)
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                }
            }
        }
        .background(Color.accentColor.opacity(0.08))
        .accessibilityHidden(true)
    }
}

/// On the home screen until an agent is connected: what agents do, and the way in.
struct AgentCallout: View {
    let setUp: () -> Void
    let later: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AgentStrip().frame(height: 120)
            VStack(alignment: .leading, spacing: 8) {
                Text("Connect agents with Tour Guide").font(.headline)
                Text("Agents can research a place, write the tour with photos and a map, and translate it, straight into your library.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Set Up Agents", action: setUp).buttonStyle(.bordered).buttonBorderShape(.capsule).fontWeight(.semibold)
                    Button("Maybe Later", action: later).buttonStyle(.borderless).foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            }
            .padding(16)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color(.separator).opacity(0.5)) }
    }
}

/// Two tiles, the agent and Tour Guide, with a dotted line running between them.
private struct Handshake: View {
    let tint: Color
    var agent: Agent?
    var connected = false
    @State private var phase = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            if let agent { AgentBadge(agent: agent, size: 64).shadow(color: .black.opacity(0.12), radius: 8, y: 4) } else { tile(Image(systemName: "sparkles"), Color(.label)) }
            ZStack {
                Line().stroke(tint.opacity(0.5), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: connected ? [] : [1, 9], dashPhase: phase))
                    .frame(height: 3)
                if connected {
                    Image(systemName: "checkmark").font(.footnote.weight(.heavy)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(tint, in: .circle)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 72)
            tile(Image(systemName: "mappin.and.ellipse"), connected ? .accentColor : tint)
        }
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { phase = -10 }
        }
    }

    private func tile(_ image: Image, _ color: Color) -> some View {
        image.font(.system(size: 26, weight: .semibold)).foregroundStyle(color == Color(.label) ? Color(.systemBackground) : .white)
            .frame(width: 64, height: 64)
            .background(color, in: .rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
    }

    private struct Line: Shape {
        nonisolated func path(in rect: CGRect) -> Path { Path { $0.move(to: CGPoint(x: 6, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX - 6, y: rect.midY)) } }
    }
}

struct AgentBadge: View {
    let agent: Agent
    var size: CGFloat = 52
    var body: some View {
        Image(systemName: agent.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(agent.tint.gradient, in: .rect(cornerRadius: size * 0.3))
    }
}

/// Shrinks a little under the finger.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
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
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let connected { Connected(agent: agent, name: connected, done: done).transition(.opacity) } else { steps.transition(.opacity) }
        }
        .animation(.smooth(duration: 0.5), value: connected)
        .background(Color(.systemGroupedBackground))
        .task { await watch() }
        .sensoryFeedback(.success, trigger: connected)
        .sheet(item: $newKey) { ConnectView(key: $0) }
    }

    private var steps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    AgentBadge(agent: agent, size: 56)
                    Text("Finish in \(agent.called)").font(.heading(.title)).fixedSize(horizontal: false, vertical: true)
                }
                Text(agent.afterAdding).font(.body).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Your code").font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                    CodeTiles(code: pairing?.code)
                    HStack(spacing: 10) {
                        Pulse(color: agent.tint)
                        Text("Waiting for \(agent.called)…").font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    Text(failure ?? String(localized: "The code changes every 10 minutes and works once."))
                        .font(.footnote).foregroundStyle(failure == nil ? .secondary : Color.red)
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
                if agent.link != nil || agent.copies != nil {
                    Button(agent.link == nil ? "Copy Again" : "Open \(agent.called) Again", systemImage: agent.link == nil ? "doc.on.doc" : "arrow.up.forward.app") {
                        if let text = agent.copies { UIPasteboard.general.string = text }
                        if let link = agent.link { openURL(link) }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                DisclosureGroup("Or, add it manually") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(agent.manual).font(.callout).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Text(agent.isCommand ? agent.setup : Agent.address)
                                .font(.system(.footnote, design: .monospaced).weight(.medium))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                                UIPasteboard.general.string = agent.isCommand ? agent.setup : Agent.address
                                withAnimation(.snappy) { copied = true }
                            }
                            .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                        }
                        .padding(12)
                        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 14))
                        if agent == .other {
                            Button("My Agent Needs a Key Instead", systemImage: "key.fill") { makeKey() }
                                .font(.subheadline.weight(.semibold))
                            Text("For agents that can’t sign in to MCP servers. You’ll get a key to paste into it.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 10)
                }
                .font(.subheadline.weight(.semibold))
                .tint(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Shows a code, swaps it for a fresh one before it runs out, and stops once an agent has used it.
    private func watch() async {
        while !Task.isCancelled && connected == nil {
            do {
                if pairing == nil || Date.now.timeIntervalSince1970 * 1000 > pairing!.expiresAt - 15_000 {
                    let fresh = try await store.api.startPairing()
                    withAnimation(.snappy) { pairing = fresh }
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

/// The code as six tiles, three and three, the way the page asks for it.
private struct CodeTiles: View {
    let code: String?
    private var characters: [String] { (code ?? "").filter { !$0.isWhitespace }.map(String.init) }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<6, id: \.self) { i in
                Group {
                    if characters.indices.contains(i) { Text(characters[i]).contentTransition(.numericText()) } else { Text(verbatim: " ") }
                }
                .font(.system(size: 30, weight: .bold, design: .monospaced))
                .frame(maxWidth: 46).frame(height: 58)
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1.5) }
                .redacted(reason: code == nil ? .placeholder : [])
                if i == 2 { Spacer().frame(width: 10) }
            }
        }
        .textSelection(.enabled)
        .accessibilityElement()
        .accessibilityLabel(code.map { String(localized: "Code: ") + $0.filter { !$0.isWhitespace }.map(String.init).joined(separator: " ") } ?? String(localized: "Getting a code"))
    }
}

/// A dot with a ring that keeps growing out of it, for waiting.
private struct Pulse: View {
    let color: Color
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(color, lineWidth: 2).scaleEffect(on ? 2.2 : 1).opacity(on ? 0 : 0.8)
            Circle().fill(color)
        }
        .frame(width: 10, height: 10)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { on = true }
        }
    }
}

/// Once the agent has signed in: what to ask it.
private struct Connected: View {
    let agent: Agent
    let name: String
    let done: () -> Void
    @State private var shown = false
    @State private var copied: String?
    @Environment(\.openURL) private var openURL

    private let asks = [
        String(localized: "Make me a Tour Guide tour of the Brooklyn Botanic Garden."),
        String(localized: "Add a stop to my food tour for the best bagel nearby."),
        String(localized: "Translate my newest tour into Spanish."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Handshake(tint: .green, agent: agent, connected: shown)
                    .padding(.top, 12)
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(name) is connected").font(.heading(.largeTitle))
                    Text("Run your first prompt. \(name) asks before it uses Tour Guide, then the tour appears in your library.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(agent.chat("") == nil ? "Tap one to copy it" : "Tap one to ask \(name)").font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                    ForEach(Array(asks.enumerated()), id: \.offset) { i, ask in
                        Button {
                            if let url = agent.chat(ask) { openURL(url) } else {
                                UIPasteboard.general.string = ask
                                withAnimation(.snappy) { copied = ask }
                            }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "text.bubble.fill").foregroundStyle(agent.tint)
                                Text(verbatim: "“\(ask)”").foregroundStyle(.primary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: copied == ask ? "checkmark" : agent.chat("") == nil ? "doc.on.doc" : "arrow.up.forward")
                                    .font(.footnote.weight(.bold)).foregroundStyle(copied == ask ? Color.green : Color(.tertiaryLabel))
                            }
                            .padding(16)
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
                        }
                        .buttonStyle(PressStyle())
                        .opacity(shown ? 1 : 0)
                        .offset(y: shown ? 0 : 12)
                        .animation(.smooth.delay(0.15 + Double(i) * 0.08), value: shown)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .navigationBarBackButtonHidden()
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done", action: done).fontWeight(.semibold) } }
        .onAppear { withAnimation(.bouncy) { shown = true } }
    }
}

extension Agent {
    /// Which agent a key belongs to, from the name it was given when the agent signed in.
    init(label: String) { self = Agent.allCases.first { $0 != .other && $0.name == label } ?? .other }

    /// The agents behind these keys, once each, in the order of this list.
    static func connected(_ keys: [AgentKey]) -> [Agent] {
        let have = Set(keys.map { Agent(label: $0.label) })
        return allCases.filter(have.contains)
    }
}

/// Asks what to make a tour of, then opens the agent with that request typed in, or copies it for an agent that lives on a computer.
struct AskAgent: View {
    let agent: Agent
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var place = ""
    @State private var copied = false
    @FocusState private var focused: Bool

    private var request: String {
        let place = place.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(localized: "Make me a Tour Guide tour of \(place).")
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    AgentBadge(agent: agent, size: 48)
                    Text("What should \(agent.called) make a tour of?").font(.heading(.title2)).fixedSize(horizontal: false, vertical: true)
                }
                TextField("A place, a neighbourhood, a museum…", text: $place, axis: .vertical)
                    .font(.title3)
                    .lineLimit(1...3)
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit(ask)
                Button(action: ask) {
                    Label(agent.chat("") == nil ? (copied ? "Copied" : "Copy for \(agent.called)") : "Ask \(agent.called)",
                          systemImage: agent.chat("") == nil ? (copied ? "checkmark" : "doc.on.doc") : "arrow.up.forward.app.fill")
                        .font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                        .background(agent.tint.gradient, in: .capsule)
                        .opacity(place.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
                }
                .buttonStyle(PressStyle())
                .disabled(place.trimmingCharacters(in: .whitespaces).isEmpty)
                if agent.chat("") == nil {
                    Text("Paste it into \(agent.called) on your computer. The tour appears in your library once it’s written.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("The tour appears in your library once it’s written.").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            .background(Color(.systemGroupedBackground))
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func ask() {
        guard !place.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let url = agent.chat(request) { openURL(url); dismiss() } else {
            UIPasteboard.general.string = request
            withAnimation(.snappy) { copied = true }
        }
    }
}
