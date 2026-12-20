import SwiftUI

/// A stop's text that lights up as it's read aloud: the sentence being spoken comes forward, and its words
/// fill with color as they're said. Tapping a sentence plays from there.
struct FollowText: View {
    let text: SpokenText
    /// The word being spoken, or nil to show everything plainly.
    let word: Int?
    let play: (Int) -> Void
    /// Reports where the line being spoken is, in the "page" coordinate space, whenever that changes.
    let lineMoved: (CGFloat) -> Void
    /// What to show after each paragraph, counting from 1, such as a photo of what it describes.
    var after: (Int) -> AnyView = { _ in AnyView(EmptyView()) }

    var body: some View {
        let sentence = word.flatMap(text.sentence)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(text.paragraphs.enumerated()), id: \.offset) { i, range in
                // Paragraphs that aren't being read get the same values each time, so they aren't redrawn.
                let isSpoken = sentence.map(range.overlaps) ?? false
                FollowParagraph(text: text, range: range, leads: i == 0, word: isSpoken ? word : nil, dimmed: word != nil, play: play, lineMoved: lineMoved)
                after(i + 1)
            }
        }
        .lineSpacing(6)
    }
}

private struct FollowParagraph: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AudioGuide.self) private var audio
    @State private var held = Held()
    let text: SpokenText
    let range: Range<Int>
    let leads: Bool
    let word: Int?
    let dimmed: Bool
    let play: (Int) -> Void
    let lineMoved: (CGFloat) -> Void

    var body: some View {
        // Joined in halves, so a long paragraph doesn't nest hundreds deep.
        animated(joined(range).font(leads ? .prose(.title3) : .prose()))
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

    /// Runs on the display's clock while this paragraph is being read, and otherwise stands still.
    private func animated(_ content: Text) -> some View {
        let sentences = text.sentences.filter(range.overlaps)
        let current = word.flatMap { word in sentences.firstIndex { $0.contains(word) } }
        let levels = Levels(values: sentences.indices.map { $0 == current ? 1 : 0 } + [dimmed ? 1 : 0])
        return TimelineView(.animation(minimumInterval: 1 / 60, paused: current == nil || !audio.isPlaying)) { _ in
            if let current { held.seconds[current] = audio.now }
            return content
                .textRenderer(FollowRenderer(levels: levels, sentences: sentences, seconds: held.seconds, times: audio.wordTimes,
                                             rest: contrast == .increased ? 0.7 : 0.4, moves: !reduceMotion))
                .animation(.smooth(duration: 0.55), value: levels)
        }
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

/// How far into the recording each sentence of a paragraph had got when it was last being read. One that's left
/// partway through fades out as it was, rather than filling up or emptying first. Not observed, as it changes every frame.
private final class Held { var seconds: [Int: Double] = [:] }

/// How far forward each sentence is, then how far the rest of the text has stepped back. From 0 to 1.
nonisolated private struct Levels: VectorArithmetic, Sendable {
    var values: [Double] = []
    static var zero: Levels { Levels() }

    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
    mutating func scale(by factor: Double) { for i in values.indices { values[i] *= factor } }
    static func + (a: Levels, b: Levels) -> Levels { combine(a, b, +) }
    static func - (a: Levels, b: Levels) -> Levels { combine(a, b, -) }

    private static func combine(_ a: Levels, _ b: Levels, _ join: (Double, Double) -> Double) -> Levels {
        Levels(values: (0..<max(a.values.count, b.values.count)).map { i in
            join(i < a.values.count ? a.values[i] : 0, i < b.values.count ? b.values[i] : 0)
        })
    }
}

nonisolated private struct FollowRenderer: TextRenderer {
    var levels: Levels
    let sentences: [Range<Int>]
    let seconds: [Int: Double]
    /// When each word of the whole text starts.
    let times: [Double]
    /// How strongly to draw what isn't being spoken.
    let rest: Double
    let moves: Bool

    var animatableData: Levels {
        get { levels }
        set { levels = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let quiet = 1 + (rest - 1) * (levels.values.last ?? 0)
        for line in layout {
            for run in line {
                guard let word = run[WordNumber.self]?.value, let i = sentences.firstIndex(where: { $0.contains(word) }),
                      i < levels.values.count, levels.values[i] > 0.001, quiet < 0.999 else {
                    draw(run, quiet, in: context)
                    continue
                }
                let level = min(1, levels.values[i])
                let (filled, risen) = progress(of: word, letters: run.count, at: seconds[i])
                let before = quiet + level * (rest + 0.12 - quiet), after = quiet + level * (1 - quiet)
                var part = context
                if moves { part.translateBy(x: 0, y: -1.5 * level * risen) }
                if filled <= 0 { draw(run, before, in: part) } else if filled >= 1 { draw(run, after, in: part) } else if !moves {
                    draw(run, before + (after - before) * filled, in: part)
                } else {
                    draw(run, before, in: part)
                    // Drawn again over itself, as far as the voice has got, with a soft edge.
                    let box = run.typographicBounds.rect, soft = box.height * 0.6
                    let edge = (box.width + soft) * filled
                    let backward = run.layoutDirection == .rightToLeft
                    let from = backward ? box.maxX - edge + soft : box.minX + edge - soft, to = backward ? from - soft : from + soft
                    part.clipToLayer(opacity: (after - before) / max(1 - before, 0.001)) { mask in
                        mask.fill(Path(box.insetBy(dx: -4, dy: -6)), with: .linearGradient(Gradient(colors: [.black, .clear]),
                                                                                            startPoint: CGPoint(x: from, y: 0), endPoint: CGPoint(x: to, y: 0)))
                    }
                    part.draw(run)
                }
            }
        }
    }

    private func draw(_ run: Text.Layout.Run, _ opacity: Double, in context: GraphicsContext) {
        var context = context
        context.opacity = opacity
        context.draw(run)
    }

    /// How much of a word has been said, and how far it has risen, from 0 to 1.
    private func progress(of word: Int, letters: Int, at now: Double?) -> (Double, Double) {
        guard let now, times.indices.contains(word), now > times[word] else { return (0, 0) }
        let since = now - times[word]
        // A word at the end of a sentence doesn't last through the pause that follows.
        let longest = 0.2 + 0.075 * Double(letters)
        let length = max(0.08, word + 1 < times.count ? min(longest, times[word + 1] - times[word]) : longest)
        let rise = min(1, since / 0.45)
        return (min(1, since / length), 1 - pow(1 - rise, 3))
    }
}
