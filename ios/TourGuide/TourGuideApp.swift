import SwiftUI

@main
struct TourGuideApp: App {
    @State private var store: Store
    @State private var audio = AudioGuide()
    @Environment(\.scenePhase) private var phase
    /// The icon's map stays over the library until it's ready, then plays out and lifts away.
    @State private var splashing = true
    @State private var revealed = false

    init() {
        #if DEBUG
        // Lets a simulator build start signed in, where Sign in with Apple needs an Apple Account.
        if let token = ProcessInfo.processInfo.environment["TG_SESSION"] { Keychain.token = token.isEmpty ? nil : token }
        #endif
        _store = State(initialValue: Store())
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                LibraryView()
                    .scaleEffect(revealed ? 1 : 1.08)
                if splashing {
                    LaunchSplash(loaded: store.isLoaded) {
                        withAnimation(.smooth(duration: 0.7)) { revealed = true }
                    } done: {
                        splashing = false
                    }
                }
            }
            .environment(store)
            .environment(audio)
            .onChange(of: phase) { if phase == .active { Task { await store.sync() } } }
            .onOpenURL { _ = store.open($0) }
            .task { await store.watchPurchases() }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let url = activity.webpageURL { _ = store.open(url) }
            }
        }
    }
}
