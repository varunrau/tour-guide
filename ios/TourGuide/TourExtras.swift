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
