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

    /// Navigation titles don't follow fontDesign.
    private func useSerifTitles() {
        func serif(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
            let size = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style).pointSize
            let plain = UIFont.systemFont(ofSize: size, weight: weight)
            return plain.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? plain
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: serif(.largeTitle, .bold)]
        UINavigationBar.appearance().titleTextAttributes = [.font: serif(.headline, .semibold)]
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .fontDesign(.serif)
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
