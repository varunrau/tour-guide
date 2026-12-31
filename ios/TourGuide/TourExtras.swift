import SwiftUI

/// The way to the agent's advice for before you set off, which has a page of its own so the stops aren't far down.
struct TipsRow: View {
    let tips: [Tip]
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "clock").font(.title2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Before you go").font(.headline)
                    Text(tips.map(\.title), format: .list(type: .and, width: .narrow)).font(.subheadline).opacity(0.7).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.footnote.bold()).opacity(0.5).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 18).padding(.vertical, 13)
            .background(Color.panel, in: .rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(PressStyle())
        .sheet(isPresented: $isOpen) { TipsPage(tips: tips) }
    }
}

private struct TipsPage: View {
    @Environment(\.dismiss) private var dismiss
    let tips: [Tip]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    Text("Before you go").heading(.page).accessibilityAddTraits(.isHeader)
                    ForEach(tips, id: \.self) { tip in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tip.title).heading(.section).accessibilityAddTraits(.isHeader)
                            Prose(text: tip.text)
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.bottom, 32)
            }
            .foregroundStyle(Color.ink)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .toolbarTitleDisplayMode(.inline)
        }
        .presentationBackground(Color.paper)
        .presentationDragIndicator(.visible)
    }
}
