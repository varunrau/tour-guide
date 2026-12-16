import SwiftUI

/// Two panes for a wide screen: pictures on the left and words on the right. On an iPhone Duo the split
/// stays clear of the fold, and with the phone half open on a table the pictures move to the upper half.
struct Panes<Pictures: View, Words: View>: View {
    @ViewBuilder let pictures: Pictures
    @ViewBuilder let words: Words

    var body: some View {
        if #available(iOS 27.1, *) {
            ArrangementView { pictures } secondary: { words }
        } else {
            HStack(spacing: 0) {
                pictures.frame(maxWidth: .infinity)
                words.frame(maxWidth: .infinity)
            }
        }
    }
}
