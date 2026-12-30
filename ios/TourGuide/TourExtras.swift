import SwiftUI

/// The way to the agent's advice for before you set off, which has a page of its own so the stops aren't far down.
struct TipsRow: View {
    let tips: [Tip]
    let color: TicketColor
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
            .foregroundStyle(color.pageInk)
            .padding(.horizontal, 18).padding(.vertical, 13)
            .background(color.panel, in: .rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(PressStyle())
        .sheet(isPresented: $isOpen) { TipsPage(tips: tips, color: color) }
    }
}

private struct TipsPage: View {
    @Environment(\.dismiss) private var dismiss
    let tips: [Tip]
    let color: TicketColor

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text("Before you go").heading(31).accessibilityAddTraits(.isHeader)
                    ForEach(tips, id: \.self) { tip in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tip.title).font(.headline).accessibilityAddTraits(.isHeader)
                            Prose(text: tip.text)
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.bottom, 32)
            }
            .foregroundStyle(color.pageInk)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .toolbarTitleDisplayMode(.inline)
        }
        .presentationBackground(color.page)
        .presentationDragIndicator(.visible)
    }
}
