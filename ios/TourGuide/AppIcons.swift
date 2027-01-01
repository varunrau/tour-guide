import SwiftUI

/// The icons the app can wear: the folded map, with a different city standing on it.
enum AppIcon: String, CaseIterable, Identifiable {
    case classic, newYork, paris, kyoto, rome, cairo, sydney, agra, sanFrancisco, athens, rio, taipei

    var id: Self { self }

    /// Its name in the asset catalog, or nil for the app's own.
    var alternate: String? { self == .classic ? nil : "AppIcon-\(rawValue)" }
    /// Its picture on the page for choosing one, as an app icon itself can't be shown inside the app.
    var preview: String { "IconPreview-\(rawValue)" }

    var name: LocalizedStringResource {
        switch self {
        case .classic: "Classic"
        case .newYork: "New York"
        case .paris: "Paris"
        case .kyoto: "Kyoto"
        case .rome: "Rome"
        case .cairo: "Cairo"
        case .sydney: "Sydney"
        case .agra: "Agra"
        case .sanFrancisco: "San Francisco"
        case .athens: "Athens"
        case .rio: "Rio de Janeiro"
        case .taipei: "Taipei"
        }
    }

    static var current: AppIcon {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternate == name } ?? .classic
    }
}

/// Every icon, to tap the one you want on your Home Screen.
struct AppIconPicker: View {
    @State private var chosen = AppIcon.current
    @State private var failure: String?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 140 : 96, maximum: 180), spacing: 16, alignment: .top)], spacing: 22) {
                ForEach(AppIcon.allCases) { icon in
                    Button { choose(icon) } label: { IconChoice(icon: icon, isChosen: icon == chosen) }
                        .buttonStyle(PressStyle())
                        .accessibilityAddTraits(icon == chosen ? .isSelected : [])
                }
            }
            .padding(.horizontal, .side).padding(.vertical, 16)
            .frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .background(Color.paper)
        .navigationTitle("App icon")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: chosen)
        .failureAlert("That didn’t work", message: $failure)
    }

    private func choose(_ icon: AppIcon) {
        guard icon != chosen else { return }
        let before = chosen
        withAnimation(.snappy) { chosen = icon }
        Task {
            do { try await UIApplication.shared.setAlternateIconName(icon.alternate) } catch {
                withAnimation(.snappy) { chosen = before }
                failure = error.localizedDescription
            }
        }
    }
}

private struct IconChoice: View {
    let icon: AppIcon
    let isChosen: Bool

    var body: some View {
        VStack(spacing: 9) {
            Image(icon.preview).resizable().scaledToFit()
                .clipShape(.rect(cornerRadius: .card))
                .padding(5)
                .overlay { RoundedRectangle(cornerRadius: .card + 5).strokeBorder(Color.ink, lineWidth: 3).opacity(isChosen ? 1 : 0) }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(Color.paper)
                        .frame(width: 26, height: 26).background(Color.ink, in: .circle)
                        .overlay { Circle().strokeBorder(Color.paper, lineWidth: 2) }
                        .scaleEffect(isChosen ? 1 : 0.5).opacity(isChosen ? 1 : 0)
                }
                .accessibilityHidden(true)
            Text(icon.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }
}
