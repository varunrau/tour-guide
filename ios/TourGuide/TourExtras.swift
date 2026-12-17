import SwiftUI

/// The agent's advice for before you set off.
struct TipsSection: View {
    let tips: [Tip]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Before you go").font(.title2.weight(.heavy))
            ForEach(tips, id: \.self) { tip in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tip.title).font(.headline)
                    Prose(text: tip.text)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Places to eat on or near the route. Each opens in Maps, or on its website if it has no location.
struct RestaurantsSection: View {
    let restaurants: [Restaurant]
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Where to eat").font(.title2.weight(.heavy)).padding(.bottom, 6)
            ForEach(restaurants, id: \.self) { place in
                Button { if let link = place.link { openURL(link) } } label: {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "fork.knife").font(.body.weight(.semibold)).foregroundStyle(Color(.systemBackground))
                            .frame(width: 32, height: 32).background(.tint, in: .circle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).font(.headline)
                            if let note = place.note, !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if place.link != nil { Image(systemName: place.lat == nil ? "safari" : "map").foregroundStyle(.tint).frame(height: 32) }
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(place.link == nil)
                .accessibilityHint(place.lat == nil ? (place.url == nil ? "" : "Opens its website") : "Opens in Maps")
                if place.lat != nil, let url = place.url {
                    Link("Website", destination: url).font(.subheadline).padding(.leading, 46).padding(.top, -6).padding(.bottom, 6)
                }
            }
        }
    }
}
