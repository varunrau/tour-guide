import SwiftUI

/// The agent's advice for before you set off.
struct TipsSection: View {
    let tips: [Tip]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Before you go").font(.heading(.title2)).padding(.bottom, 14)
            ForEach(tips, id: \.self) { tip in
                VStack(alignment: .leading, spacing: 6) {
                    Text(tip.title).font(.headline)
                    Prose(text: tip.text)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
