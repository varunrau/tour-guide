import AVFoundation

/// A stop's text split into the words, sentences and paragraphs that light up as it's read aloud.
nonisolated struct SpokenText: Equatable, Sendable {
    struct Word: Equatable, Sendable {
        let text: AttributedString
        let plain: String
        let link: URL?
    }
    let words: [Word]
    /// Ranges of words. Every word is in exactly one of each.
    let paragraphs: [Range<Int>]
    let sentences: [Range<Int>]

    init(_ text: String) {
        var words: [Word] = [], paragraphs: [Range<Int>] = [], sentences: [Range<Int>] = []
        for paragraph in text.components(separatedBy: "\n\n") {
            let styled = (try? AttributedString(markdown: paragraph, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(paragraph)
            let first = words.count
            var open = first, start: AttributedString.Index?
            func finish(at end: AttributedString.Index) {
                guard let from = start else { return }
                let piece = styled[from..<end], plain = String(piece.characters)
                words.append(Word(text: AttributedString(piece), plain: plain, link: piece.runs.lazy.compactMap(\.link).first))
                start = nil
                let last = plain.last { !"\"'”’)]»".contains($0) }
                if let last, ".!?…".contains(last) { sentences.append(open..<words.count); open = words.count }
            }
            for i in styled.characters.indices {
                if styled.characters[i].isWhitespace { finish(at: i) } else if start == nil { start = i }
            }
            finish(at: styled.endIndex)
            if open < words.count { sentences.append(open..<words.count) }
            if first < words.count { paragraphs.append(first..<words.count) }
        }
        self.words = words; self.paragraphs = paragraphs; self.sentences = sentences
    }

    func sentence(containing word: Int) -> Range<Int>? { sentences.first { $0.contains(word) } }

    /// The word being spoken, given when each one starts.
    static func word(at seconds: Double, in times: [Double]) -> Int? {
        var low = 0, high = times.count
        while low < high {
            let middle = (low + high) / 2
            if times[middle] <= seconds { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? low - 1 : nil
    }
}

/// Works out when each word is spoken in a recording that came without word times. It finds the pauses,
/// matches them to the ends of sentences, then shares out the time in between by the length of each word.
nonisolated enum WordTiming {
    struct Pause { let start, end: Double }

    /// Nil if the recording can't be the text read aloud, going by its length.
    static func estimate(_ text: SpokenText, from file: URL) throws -> [Double]? {
        let (pauses, length) = try pauses(in: file)
        return estimate(text, pauses: pauses, length: length)
    }

    static func estimate(_ text: SpokenText, pauses: [Pause], length: Double) -> [Double]? {
        guard !text.words.isEmpty, length > 0, (70...280).contains(Double(text.words.count) / length * 60) else { return nil }
        let quiet = pauses.filter { $0.start > 0.01 && $0.end < length - 0.01 }
        // Positions on a clock that stops during pauses.
        var spoken = 0.0, at = pauses.first { $0.start <= 0.01 }?.end ?? 0
        var gaps: [(position: Double, pause: Pause)] = []
        for pause in quiet { spoken += pause.start - at; gaps.append((spoken, pause)); at = pause.end }
        let total = spoken + (pauses.last { $0.end >= length - 0.01 }?.start ?? length) - at
        guard total > 0 else { return nil }

        let weights = text.words.map(weight)
        var sums = [0.0]
        for w in weights { sums.append(sums.last! + w) }
        let rate = total / sums.last!

        // Choose a pause for the end of each sentence so that every sentence gets about the time its length suggests.
        let ends = text.sentences.dropLast().map { sums[$0.upperBound] * rate }
        let paragraphEnds = Set(text.paragraphs.map(\.upperBound))
        let slack = max(5, total * 0.08)
        struct Choice { var cost: Double; var position: Double; var previous: Int }
        var table: [[Choice]] = [[Choice(cost: 0, position: 0, previous: -1)]]
        for (i, expected) in ends.enumerated() {
            let wanted = expected - (i > 0 ? ends[i - 1] : 0)
            let closesParagraph = paragraphEnds.contains(text.sentences[i].upperBound)
            var options = gaps.filter { abs($0.position - expected) < slack }.map { gap in
                (gap.position, (closesParagraph ? 0.5 : 0.25) / max(0.06, gap.pause.end - gap.pause.start) * 0.35)
            }
            options.append((expected, 4)) // perhaps the reader didn't pause at all
            table.append(options.map { position, penalty in
                var best = Choice(cost: .infinity, position: position, previous: 0)
                for (j, before) in table[i].enumerated() where before.position < position {
                    let error = (position - before.position - wanted) / (0.25 + 0.16 * wanted)
                    let cost = before.cost + error * error + penalty
                    if cost < best.cost { best.cost = cost; best.previous = j }
                }
                return best
            })
        }
        let lastLength = total - (ends.last ?? 0)
        var pick = table.last!.indices.min { a, b in
            func cost(_ c: Choice) -> Double { let e = (total - c.position - lastLength) / (0.25 + 0.16 * lastLength); return c.cost + e * e }
            return cost(table.last![a]) < cost(table.last![b])
        }!
        guard table.last![pick].cost.isFinite else { return spread(sums, over: [(0, 0), (sums.last!, total)], gaps: gaps, lead: pauses.first { $0.start <= 0.01 }?.end ?? 0) }
        var anchors: [(weight: Double, position: Double)] = [(sums.last!, total)]
        for i in stride(from: table.count - 1, to: 0, by: -1) {
            anchors.append((sums[text.sentences[i - 1].upperBound], table[i][pick].position))
            pick = table[i][pick].previous
        }
        anchors.append((0, 0))
        return spread(sums, over: anchors.reversed(), gaps: gaps, lead: pauses.first { $0.start <= 0.01 }?.end ?? 0)
    }

    private static func spread(_ sums: [Double], over anchors: [(weight: Double, position: Double)], gaps: [(position: Double, pause: Pause)], lead: Double) -> [Double] {
        var segment = 0, gap = 0, paused = lead
        return sums.dropLast().map { sum in
            while segment + 2 < anchors.count, anchors[segment + 1].weight <= sum + 1e-9 { segment += 1 }
            let (a, b) = (anchors[segment], anchors[segment + 1])
            let position = a.position + (b.position - a.position) * (sum - a.weight) / max(b.weight - a.weight, 1e-9)
            while gap < gaps.count, gaps[gap].position <= position + 0.03 { paused += gaps[gap].pause.end - gaps[gap].pause.start; gap += 1 }
            return position + paused
        }
    }

    /// Roughly how long a word takes to say. Digits are read out in full, so they count for more.
    private static func weight(_ word: SpokenText.Word) -> Double {
        word.plain.reduce(1.2) { $0 + ($1.isNumber ? 3.2 : $1.isLetter ? 1 : 0) }
    }

    static func pauses(in url: URL) throws -> ([Pause], Double) {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate, window = Int(rate / 50)
        guard window > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(window * 500)) else { return ([], 0) }
        var levels: [Float] = []
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { break }
            for start in stride(from: 0, to: Int(buffer.frameLength), by: window) {
                let count = min(window, Int(buffer.frameLength) - start)
                levels.append((0..<count).reduce(Float(0)) { $0 + samples[start + $1] * samples[start + $1] } / Float(count))
            }
        }
        // Quiet means well below the level of speech in this recording.
        let sorted = levels.sorted()
        guard let loud = sorted.isEmpty ? nil : sorted[sorted.count * 8 / 10], loud > 0 else { return ([], Double(levels.count) / 50) }
        let limit = max(loud * 0.004, sorted[sorted.count / 50] * 3)
        var pauses: [Pause] = [], start: Int?
        for i in 0...levels.count {
            if i < levels.count, levels[i] < limit { start = start ?? i; continue }
            if let from = start, i - from >= 5 { pauses.append(Pause(start: Double(from) / 50, end: Double(i) / 50)) }
            start = nil
        }
        return (pauses, Double(levels.count) / 50)
    }
}
