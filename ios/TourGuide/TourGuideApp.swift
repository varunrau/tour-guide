import SwiftUI

@main
struct TourGuideApp: App {
    @State private var store: Store
    @State private var audio = AudioGuide()
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        // Lets a simulator build start signed in, where Sign in with Apple needs an Apple Account.
        if let token = ProcessInfo.processInfo.environment["TG_SESSION"] { Keychain.token = token.isEmpty ? nil : token }
        #endif
        _store = State(initialValue: Store())
        useSerifTitles()
    }

    /// Navigation titles in the same serif as the other headers.
    private func useSerifTitles() {
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFont.heading(.largeTitle)]
        UINavigationBar.appearance().titleTextAttributes = [.font: UIFont.heading(.headline, weight: .regular)]
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(store)
                .environment(audio)
                .onChange(of: phase) { if phase == .active { Task { await store.sync() } } }
                .onOpenURL { _ = store.open($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { _ = store.open(url) }
                }
        }
    }
}
