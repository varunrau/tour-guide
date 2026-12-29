import SwiftUI

/// Opened from an invitation: someone at a place accepts the tour made for it, and can edit it from then on.
struct ClaimView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let code: String
    @State private var invite: Invite?
    @State private var failure: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Spacer()
                TicketFan(symbol: "building.columns.fill").padding(.bottom, 14)
                if let invite {
                    Text("A tour for \(invite.place.isEmpty ? invite.title : invite.place)").font(.heading(.title)).multilineTextAlignment(.center)
                    if invite.accepted {
                        Text("Someone has already accepted this tour.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    } else {
                        Text("“\(invite.title)” was made for your visitors. It’s private until you accept it. Once you do, you can change anything in it, here or with an AI agent.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    Spacer()
                    Button("Preview the Tour") { dismiss(); store.path = [invite.tourId] }.fontWeight(.semibold).frame(minHeight: 44)
                    if !invite.accepted {
                        if store.isSignedIn {
                            Button { accept(invite) } label: { Text("Accept") }
                                .buttonStyle(TicketButtonStyle()).disabled(working)
                        } else {
                            Text("Sign in to accept it.").font(.footnote).foregroundStyle(.secondary)
                            AppleSignInButton(failure: $failure)
                        }
                    }
                } else if failure == nil {
                    ProgressView()
                    Spacer()
                } else {
                    Spacer()
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .task {
            do { invite = try await store.api.invite(code) } catch { failure = error.localizedDescription }
        }
        .failureAlert("That didn’t work", message: $failure)
    }

    private func accept(_ invite: Invite) {
        working = true
        Task {
            defer { working = false }
            do { try await store.accept(code, tour: invite.tourId); dismiss() } catch { failure = error.localizedDescription }
        }
    }
}
