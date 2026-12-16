import SwiftUI

/// A stop's text that lights up as it's read aloud: the sentence being spoken stands out and its current
/// word is marked. Tapping a sentence plays from there.
struct FollowText: View {
    let text: SpokenText
    /// The word being spoken, or nil to show everything plainly.
    let word: Int?
    let play: (Int) -> Void
    /// Reports where the line being spoken is, in the "page" coordinate space, whenever that changes.
    let lineMoved: (CGFloat) -> Void

    var body: some View {
        let sentence = word.flatMap(text.sentence)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(text.paragraphs.enumerated()), id: \.offset) { i, range in
                // Paragraphs that aren't being read get the same values each time, so they aren't redrawn.
                let isSpoken = sentence.map(range.overlaps) ?? false
                FollowParagraph(text: text, range: range, leads: i == 0, word: isSpoken ? word : nil, sentence: isSpoken ? sentence : nil,
                                dimmed: word != nil, play: play, lineMoved: lineMoved)
            }
        }
        .lineSpacing(6)
    }
}

private struct FollowParagraph: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.colorSchemeContrast) private var contrast
    let text: SpokenText
    let range: Range<Int>
    let leads: Bool
    let word: Int?
    let sentence: Range<Int>?
    let dimmed: Bool
    let play: (Int) -> Void
    let lineMoved: (CGFloat) -> Void

    var body: some View {
        // Joined in halves, so a long paragraph doesn't nest hundreds deep.
        joined(range)
            .font(leads ? .title3 : .body)
            .textRenderer(FollowRenderer(word: word, sentence: sentence, rest: dimmed ? (contrast == .increased ? 0.75 : 0.5) : 1))
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { space in
                    let line = word.flatMap { Self.line(of: $0, in: layouts, space) }
                    Color.clear.contentShape(.rect)
                        .onTapGesture { tapped(Self.word(at: $0, in: layouts, space)) }
                        .onChange(of: line, initial: true) { if let line { lineMoved(line + space.frame(in: .named("page")).minY) } }
                }
                .accessibilityHidden(true)
            }
            .accessibilityAction(named: "Play from here") { play(range.lowerBound) }
    }

    private func joined(_ range: Range<Int>) -> Text {
        guard range.count > 1 else {
            let i = range.lowerBound
            let word = Text(text.words[i].text).customAttribute(WordNumber(value: i))
            return i + 1 < self.range.upperBound ? Text("\(word) ") : word
        }
        let middle = range.lowerBound + range.count / 2
        return Text("\(joined(range.lowerBound..<middle))\(joined(middle..<range.upperBound))")
    }

    private func tapped(_ word: Int?) {
        guard let word else { return }
        if let link = text.words[word].link { openURL(link) } else { play(text.sentence(containing: word)?.lowerBound ?? word) }
    }

    private static func line(of word: Int, in layouts: Text.LayoutKey.Value, _ space: GeometryProxy) -> CGFloat? {
        for item in layouts {
            for line in item.layout where line.contains(where: { $0[WordNumber.self]?.value == word }) {
                return space[item.origin].y + line.typographicBounds.rect.midY
            }
        }
        return nil
    }

    /// The word nearest to a tap, on the line nearest to it.
    private static func word(at point: CGPoint, in layouts: Text.LayoutKey.Value, _ space: GeometryProxy) -> Int? {
        for item in layouts {
            let origin = space[item.origin], at = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            let line = item.layout.min { abs($0.typographicBounds.rect.midY - at.y) < abs($1.typographicBounds.rect.midY - at.y) }
            func distance(_ run: Text.Layout.Run) -> CGFloat {
                let box = run.typographicBounds.rect
                return max(box.minX - at.x, at.x - box.maxX, 0)
            }
            if let run = line?.filter({ $0[WordNumber.self] != nil }).min(by: { distance($0) < distance($1) }) { return run[WordNumber.self]?.value }
        }
        return nil
    }
}

nonisolated private struct WordNumber: TextAttribute { let value: Int }

nonisolated private struct FollowRenderer: TextRenderer {
    let word: Int?
    let sentence: Range<Int>?
    /// How strongly to draw what isn't being spoken.
    let rest: Double

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                let number = run[WordNumber.self]?.value
                if let number, number == word {
                    let box = run.typographicBounds.rect.insetBy(dx: -3, dy: -1)
                    context.fill(Path(roundedRect: box, cornerRadius: 6), with: .style(.tint.opacity(0.32)))
                }
                var part = context
                part.opacity = number.flatMap { sentence?.contains($0) } ?? false ? 1 : rest
                part.draw(run)
            }
        }
    }
}
