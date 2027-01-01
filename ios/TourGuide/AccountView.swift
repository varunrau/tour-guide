import AuthenticationServices
import SwiftUI

struct AccountView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var keys: [AgentKey] = []
    @State private var connecting = false
    @State private var working = false
    @State private var confirmingDelete = false
    @State private var failure: String?
    /// Whether this person sells tours, as a place that accepted one or as the maker of one with a price.
    @State private var sells = false

    var body: some View {
        NavigationStack {
            Group { if store.isSignedIn { account } else { SignInView(failure: $failure) } }
                .navigationTitle("Account")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { CloseButton { dismiss() } }
                .failureAlert("That didn’t work", message: $failure)
                .sheet(isPresented: $connecting, onDismiss: { Task { await loadKeys() } }) { ConnectFlow() }
        }
    }

    private var account: some View {
        Form {
            Group {
                if let name = store.user?.name { Section { LabeledContent("Signed in as", value: name).foregroundStyle(Color.ink) } }
                if sells {
                    Section { NavigationLink { EarningsView() } label: { Label("Sales and Payouts", systemImage: "dollarsign.circle") } }
                }
                Section {
                    Button("Connect an Agent", systemImage: "sparkles") { connecting = true }
                    ForEach(keys) { key in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(key.label).foregroundStyle(Color.ink)
                            Group {
                                if let used = key.lastUsedAt { Text("Last used \(Date(timeIntervalSince1970: used / 1000).formatted(.relative(presentation: .named)))") } else { Text("Not used yet") }
                            }
                                .font(.subheadline).foregroundStyle(Color.soft)
                        }
                        .swipeActions { Button("Revoke", role: .destructive) { revoke(key) } }
                    }
                } header: { Text("AI agents") } footer: {
                    Text("An agent can create, edit and delete your tours. Swipe left on one to revoke its access.").note().foregroundStyle(Color.soft)
                }
                Section { DownloadSetting() }
                Section { NavigationLink { AppIconPicker() } label: { Label("App Icon", systemImage: "app.badge.checkmark").foregroundStyle(Color.ink) } }
                Section {
                    Button("Sign Out") { Task { await store.signOut(); dismiss() } }
                    Button("Delete Account", role: .destructive) { confirmingDelete = true }
                } footer: {
                    // A footer shows only the first of several views.
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Narration uses [Pocket TTS](https://huggingface.co/kyutai/pocket-tts) by Kyutai, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), converted to Core ML by FluidInference.").font(.caption).foregroundStyle(Color.soft)
                        Text("Maps on tickets © [OpenStreetMap](https://www.openstreetmap.org/copyright), from [OpenFreeMap](https://openfreemap.org).").font(.caption).foregroundStyle(Color.soft)
                    }
                }
            }
            .listRowBackground(Color.panel)
        }
        .onPaper()
        .task { await loadKeys() }
        .task { if let summary = try? await store.api.partner() { sells = summary.selling == true && !summary.tours.isEmpty } }
        .confirmationDialog("Delete your account?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Account", role: .destructive) {
                attempt { try await store.deleteAccount(); dismiss() }
            }
        } message: { Text("This deletes every tour you’ve made, for everyone you shared it with. It can’t be undone.") }
    }

    private func attempt(_ action: @escaping () async throws -> Void) {
        Task {
            working = true
            defer { working = false }
            do { try await action() } catch { failure = error.localizedDescription }
        }
    }

    private func loadKeys() async { if let k = try? await store.api.agentKeys() { keys = k } }

    private func revoke(_ key: AgentKey) {
        attempt { try await store.api.revokeAgentKey(key.id); await loadKeys() }
    }
}

private struct SignInView: View {
    @Binding var failure: String?

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            TicketFan(symbol: "headphones").padding(.bottom, 18)
            Text("Make your own tours").heading(.page).foregroundStyle(Color.ink)
            Text("Sign in to connect an AI agent and keep your tours together. You don’t need an account to open a tour someone shared.")
                .story().foregroundStyle(Color.soft).multilineTextAlignment(.center)
            Spacer()
            AppleSignInButton(failure: $failure)
            NavigationLink { AppIconPicker() } label: {
                Text("App Icon").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    .frame(minHeight: 44).padding(.horizontal, 16).contentShape(.rect)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.paper)
    }
}

/// Sign in with Apple, wherever the app needs an account.
struct AppleSignInButton: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Binding var failure: String?
    @State private var nonce = ""
    @State private var working = false

    var body: some View {
        SignInWithAppleButton(.signIn) { request in
            nonce = UUID().uuidString + UUID().uuidString
            request.requestedScopes = [.fullName]
            request.nonce = sha256(nonce)
        } onCompletion: { finish($0) }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        .frame(height: 52)
        .clipShape(.capsule)
        .disabled(working)
        .opacity(working ? 0.5 : 1)
    }

    private func finish(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { failure = error.localizedDescription }
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
                failure = String(localized: "Apple didn’t return a sign-in token.")
                return
            }
            let name = credential.fullName.map { $0.formatted() }.flatMap { $0.isEmpty ? nil : $0 }
            Task {
                working = true
                defer { working = false }
                do { try await store.signIn(identityToken: token, nonce: nonce, name: name) } catch { failure = error.localizedDescription }
            }
        }
    }
}

/// Tours save themselves for offline use; this says whether they may use mobile data to do it.
private struct DownloadSetting: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        Toggle("Download Tours over Cellular", systemImage: "antenna.radiowaves.left.and.right", isOn: $store.cellularDownloads).foregroundStyle(Color.ink)
    }
}

/// Everything an agent needs, shown once because the server keeps only a hash of the key.
struct ConnectView: View {
    @Environment(\.dismiss) private var dismiss
    let key: NewAgentKey
    @State private var copied: LocalizedStringKey?

    private var instructions: String {
        """
        Use Tour Guide to make me a self-guided audio tour of [PLACE].

        Connect to the MCP server at \(API.origin.absoluteString)/mcp with the header "Authorization: Bearer \(key.key)".
        If you can't use MCP, use the REST API with the same header. Documentation for both: \(API.origin.absoluteString)/docs

        When you're done, send me the share link.
        """
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Text(instructions).note().foregroundStyle(Color.ink).textSelection(.enabled)
                        copyButton("Copy Instructions", instructions)
                    } header: { Text("Paste this to your agent") } footer: { Text("Replace [PLACE] with anywhere you like.").note().foregroundStyle(Color.soft) }
                    Section {
                        copyButton("Copy MCP Address", "\(API.origin.absoluteString)/mcp/\(key.key)")
                    } header: { Text("Apps that only ask for a URL") } footer: {
                        Text("Use this for a custom connector in an app like Claude. The address includes your key, so treat it like a password.").note().foregroundStyle(Color.soft)
                    }
                    Section { copyButton("Copy Key", key.key) } footer: { Text("This key won’t be shown again. You can always make another.").note().foregroundStyle(Color.soft) }
                }
                .listRowBackground(Color.panel)
            }
            .onPaper()
            .navigationTitle("Connect an Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
        }
        .interactiveDismissDisabled(copied == nil)
    }

    private func copyButton(_ title: LocalizedStringKey, _ value: String) -> some View {
        Button { UIPasteboard.general.string = value; copied = title } label: {
            Label(copied == title ? "Copied" : title, systemImage: copied == title ? "checkmark" : "doc.on.doc")
        }
    }
}
