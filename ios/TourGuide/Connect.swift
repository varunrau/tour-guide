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

    /// The Tour Guide GPT, once there is one: ChatGPT then needs no setup at all, just a sign-in.
    static var gpt: URL?
    var viaGPT: Bool { self == .chatGPT && Self.gpt != nil }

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
            url.queryItems = [.init(name: "modal", value: "add-custom-connector"), .init(name: "connectorName", value: "Tour Guide"), .init(name: "connectorUrl", value: Self.address)]
            return url.url
        case .chatGPT: return Self.gpt.flatMap { chatGPT($0, String(localized: "Connect to my Tour Guide account and list my tours.")) } ?? URL(string: "https://chatgpt.com/plugins")
        default: return nil
        }
    }

    /// A new chat with this already typed in, where the agent offers one.
    func chat(_ text: String) -> URL? {
        switch self {
        case .claude: chatGPT(URL(string: "https://claude.ai/new")!, text)
        case .chatGPT: chatGPT(Self.gpt ?? URL(string: "https://chatgpt.com/")!, text)
        default: nil
        }
    }

    private func chatGPT(_ base: URL, _ text: String) -> URL? {
        var url = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        url.queryItems = (url.queryItems ?? []) + [.init(name: "q", value: text)]
        return url.url
    }

    /// Where the address or command goes, and how to start signing in.
    var instructions: LocalizedStringKey {
        if viaGPT { return "ChatGPT asks to sign in to Tour Guide the first time. Allow it, and a Tour Guide page opens." }
        return switch self {
        case .claude: "Claude opens with Tour Guide already filled in. Choose **Add**, then **Connect**."
        case .chatGPT: "The address is already copied. In ChatGPT, choose **+**, then **Add custom MCP server**. Name it Tour Guide, paste the address and pick **OAuth**."
        case .claudeCode: "Run it in a terminal. Then, in Claude Code, type **/mcp**, pick tour-guide and choose **Authenticate**."
        case .codex: "Run it in a terminal, then run **codex mcp login tour-guide**."
        case .other: "Add it to your agent as an MCP server. When it asks you to sign in, a Tour Guide page opens."
        }
    }
}

/// Connecting an agent: pick yours, follow its steps, then type the code this phone shows into the page it opens.
struct ConnectFlow: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var path: [Agent] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 18) {
                        Handshake(tint: .accentColor)
                        Text("Which AI do you use?").font(.heading(.largeTitle))
                        Text("Your AI writes the tours, and Tour Guide plays them. Pick yours to link the two. There’s no key to copy.")
                            .font(.body).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(Agent.allCases.filter { $0 != .other }) { agent in
                            NavigationLink(value: agent) { AgentCard(agent: agent) }
                                .buttonStyle(PressStyle())
                        }
                    }
                    NavigationLink(value: Agent.other) {
                        HStack(spacing: 14) {
                            AgentBadge(agent: .other, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Agent.other.name).font(.headline)
                                Text(Agent.other.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
                        }
                        .padding(16)
                        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
                    }
                    .buttonStyle(PressStyle())
                    Label("You approve each agent with a code from this phone, and you can turn any of them off in Account.", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
            .navigationDestination(for: Agent.self) { AgentSteps(agent: $0) { dismiss() } }
            .task { if Agent.gpt == nil { Agent.gpt = try? await store.api.agents().chatgpt } }
        }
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

private struct AgentBadge: View {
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

private struct AgentCard: View {
    let agent: Agent
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AgentBadge(agent: agent)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).font(.headline).foregroundStyle(.primary)
                Text(agent.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "arrow.up.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary).padding(16)
        }
    }
}

/// Shrinks a little under the finger.
private struct PressStyle: ButtonStyle {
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
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    AgentBadge(agent: agent, size: 56)
                    Text("Add Tour Guide to \(agent.called)").font(.heading(.title)).fixedSize(horizontal: false, vertical: true)
                }
                Text("You only do this once. Then ask for a tour of anywhere, and it appears in your library.")
                    .foregroundStyle(.secondary).padding(.top, 12).padding(.bottom, 24)
                    .fixedSize(horizontal: false, vertical: true)

                if let link = agent.link {
                    Step(number: 1, done: copied, title: agent == .claude ? "Open Claude" : "Open ChatGPT") {
                        Button {
                            if agent == .chatGPT && !agent.viaGPT { UIPasteboard.general.string = agent.setup }
                            withAnimation(.snappy) { copied = true }
                            openURL(link)
                        } label: {
                            Label(agent == .claude ? "Add to Claude" : agent.viaGPT ? "Open Tour Guide in ChatGPT" : "Copy Address and Open ChatGPT", systemImage: "arrow.up.forward.app.fill")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(agent.tint.gradient, in: .capsule)
                        }
                        .buttonStyle(PressStyle())
                    }
                } else {
                Step(number: 1, done: copied, title: agent.isCommand ? "Copy this command" : "Copy the address") {
                        (agent.isCommand ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
                            Text(agent.isCommand ? agent.setup : agent.setup.replacingOccurrences(of: "https://", with: ""))
                                .font(.system(agent.isCommand ? .subheadline : .body, design: .monospaced).weight(.medium))
                                .lineLimit(agent.isCommand ? nil : 1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                            Button {
                                UIPasteboard.general.string = agent.setup
                                withAnimation(.snappy) { copied = true }
                            } label: {
                                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .background(copied ? Color.green : Color.accentColor, in: .capsule)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .buttonStyle(PressStyle())
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
                        if !agent.isCommand {
                            Text("It’s the same for everyone, so it’s fine to share. The code below is what gives your agent access.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Step(number: 2, done: false, title: agent.isCommand ? "Run it and sign in" : agent == .claude ? "Choose Add, then Connect" : agent.viaGPT ? "Sign in when ChatGPT asks" : "Paste it into \(agent.called)") {
                    Text(agent.instructions).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                Step(number: 3, done: false, title: "Type this code on the page that opens", last: true) {
                    CodeTiles(code: pairing?.code)
                    HStack(spacing: 10) {
                        Pulse(color: agent.tint)
                        Text("Waiting for \(agent.called)…").font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    Text(failure ?? String(localized: "The code changes every 10 minutes and works once."))
                        .font(.footnote).foregroundStyle(failure == nil ? .secondary : Color.red)
                }
                if agent == .other {
                    VStack(alignment: .leading, spacing: 6) {
                        Button("My Agent Needs a Key Instead", systemImage: "key.fill") { makeKey() }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                        Text("For agents that can’t sign in to MCP servers. You’ll get a key to paste into it.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.top, 20)
                }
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

/// A numbered step on a line that runs down to the next one.
private struct Step<Content: View>: View {
    let number: Int
    let done: Bool
    let title: LocalizedStringKey
    var last = false
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(done ? Color.green : Color.accentColor)
                    if done { Image(systemName: "checkmark").font(.footnote.weight(.heavy)) } else { Text(verbatim: "\(number)").font(.subheadline.weight(.bold)) }
                }
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .animation(.snappy, value: done)
                if !last { Rectangle().fill(Color(.separator)).frame(width: 2).frame(maxHeight: .infinity).padding(.vertical, 6) }
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline).padding(.top, 4)
                content
            }
            .padding(.bottom, last ? 0 : 28)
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
                    Text("Ask it for a tour of anywhere. It appears in your library once it’s written.")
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
