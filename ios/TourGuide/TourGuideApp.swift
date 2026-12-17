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
        useBoldTitles()
    }

    /// Navigation titles as heavy as the rest of the app's.
    private func useBoldTitles() {
        func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
            UIFont.systemFont(ofSize: UIFontDescriptor.preferredFontDescriptor(withTextStyle: style).pointSize, weight: weight)
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: font(.largeTitle, .heavy)]
        UINavigationBar.appearance().titleTextAttributes = [.font: font(.headline, .bold)]
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(store)
                .environment(audio)
                .onChange(of: phase) { if phase == .active { Task { await store.updateOnWiFi() } } }
                .onOpenURL { _ = store.open($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { _ = store.open(url) }
                }
        }
    }
}
