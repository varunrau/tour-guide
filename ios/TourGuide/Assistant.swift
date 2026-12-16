import Foundation
import FoundationModels
import NaturalLanguage

/// Something the assistant can answer from, and where it came from.
nonisolated struct Passage: Sendable {
    enum Origin: Hashable, Sendable {
        case tour(String)
        case stop(tour: String, number: Int, title: String)
        /// The agent's notes on a page, or the page itself if it was opened.
        case source(Source, opened: Bool)

        /// The same for two sets of notes on one page.
        var key: String {
            switch self {
            case .tour(let title): title
            case .stop(let tour, let number, _): "\(tour) \(number)"
            case .source(let source, _): source.url.absoluteString
            }
        }
    }
    let text: String
    let origin: Origin
}

/// Finds the passages that share the most telling words with a question. Rare words count for more.
nonisolated struct Ranking {
    private let passages: [Passage]
    private let stems: [Set<String>]
    private let weight: [String: Double]

    init(_ passages: [Passage]) {
        self.passages = passages
        stems = passages.map { Self.stems(of: $0.text) }
        var count: [String: Int] = [:]
        for set in stems { for stem in set { count[stem, default: 0] += 1 } }
        weight = count.mapValues { log(1 + Double(passages.count) / Double($0)) }
    }

    func scores(for text: String) -> [Double] {
        let wanted = Self.stems(of: text)
        return stems.map { $0.intersection(wanted).reduce(0) { $0 + (weight[$1] ?? 0) } }
    }

    /// The best matches that fit in so many characters, in their original order.
    func best(for text: String, characters: Int, always: (Int) -> Bool = { _ in false }) -> [Passage] {
        let scores = scores(for: text)
        let order = passages.indices.sorted { (always($0) ? 1 : 0, scores[$0], -$0) > (always($1) ? 1 : 0, scores[$1], -$1) }
        var room = characters, chosen: [Int] = []
        for i in order where (always(i) || scores[i] > 0) && passages[i].text.count <= room {
            room -= passages[i].text.count
            chosen.append(i)
        }
        return chosen.sorted().map { passages[$0] }
    }

    /// Word beginnings without accents, so "designed" finds "designer" and "jardin" finds "Jardín".
    static func stems(of text: String) -> Set<String> {
        Set(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }
            .filter { $0.count > 2 && !common.contains(String($0)) }.map { String($0.prefix(5)) })
    }
    private static let common: Set<String> = ["the", "and", "was", "were", "for", "are", "with", "what", "when", "where", "which", "who", "why", "how", "did", "does", "this", "that", "they", "them",
                                              "from", "have", "has", "had", "you", "can", "there", "here", "its", "about", "tell", "would", "could", "our", "your", "not", "but", "one", "into", "than", "then"]
}

/// Answers questions about a tour with Apple's on-device model. It sees the tour, the notes on its sources and,
/// when those fall short, the source pages themselves. It never opens any other page.
@MainActor struct Assistant {
    struct Answer {
        var text: String
        var origins: [Passage.Origin]
        /// False if neither the tour nor its sources had the answer.
        var isKnown = true
        /// Pages that were opened for it.
        var opened: [Source] = []
        /// True if a source page couldn't be opened.
        var isCutOff = false
        /// True if looking it up added nothing to an answer that was already there.
        var foundNoMore = false
    }
    enum Step { case thinking, reading(Source), writing(String) }

    let tour: Tour
    let stop: Stop
    /// Tours inside this one that are on the phone.
    var inside: [Tour] = []
    var isOnline = true
    /// How many tokens the model can hold: 8,192 on recent phones, 4,096 on iOS 26, and 0 if it hasn't loaded yet.
    var memory = Self.model.contextSize

    private static let missing = "NOT FOUND"
    static var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) } // history has wars and murders in it

    /// - Parameters:
    ///   - earlier: The last exchange, so "who was he?" makes sense.
    ///   - lookUp: Opens the source pages whether or not they seem needed.
    func answer(_ question: String, after earlier: (question: String, answer: String)? = nil, lookUp: Bool = false, step: (Step) -> Void = { _ in }) async throws -> Answer {
        step(.thinking)
        // Tokens are about four characters. Leaves over half of the model's memory for instructions, pages and the answer.
        var room = min(max(memory, 4096), 8192) * 4 * 3 / 10
        let known = library
        let here = known.indices.filter { isHere(known[$0].origin) }
        while true {
            let topic = [question, earlier?.question ?? ""].joined(separator: " ")
            let ranking = Ranking(known)
            var passages = here.map { known[$0] }
            do {
                if !lookUp {
                    // This stop by itself first, or facts about another place get mixed in.
                    if !isAboutElsewhere(question), passages.reduce(0, { $0 + $1.text.count }) < room,
                       let text = try await reply(to: question, after: earlier, from: passages, step: step) { return finish(text, passages) }
                    passages = ranking.best(for: topic, characters: room) { here.contains($0) }
                    if let text = try await reply(to: question, after: earlier, from: passages, isWide: true, step: step) { return finish(text, passages) }
                }
                guard isOnline else { return Answer(text: "", origins: [], isKnown: false) }
                var opened: [Source] = [], isCutOff = false
                for source in pages(for: topic, isElsewhere: isAboutElsewhere(question)).prefix(2) {
                    step(.reading(source))
                    let found: [Passage]
                    do { found = try await read(source, for: topic, characters: room / 3) } catch { isCutOff = true; continue }
                    opened.append(source)
                    if found.isEmpty { continue }
                    passages = ranking.best(for: topic, characters: room / 3) { here.contains($0) } + found
                    step(.thinking)
                    let isLocal = stop.sources?.contains { $0.url == source.url } == true
                    if let text = try await reply(to: question, after: earlier, from: passages, isWide: !isLocal, step: step) {
                        var answer = finish(text, passages)
                        answer.opened = opened
                        return answer
                    }
                }
                try Task.checkCancellation()
                return Answer(text: "", origins: [], isKnown: false, opened: opened, isCutOff: isCutOff)
            } catch where Self.problem(error) == .tooLong && room > 1500 { room /= 2 }
        }
    }

    // MARK: What it knows

    private func isHere(_ origin: Passage.Origin) -> Bool {
        switch origin {
        case .stop(let id, let number, _): id == tour.id && tour.stops[number - 1].id == stop.id
        case .source(let source, _): stop.sources?.contains(source) == true
        case .tour: false
        }
    }

    /// Whether a question is about another stop or the whole tour.
    private func isAboutElsewhere(_ question: String) -> Bool {
        if question.contains(/(?i)\b(stops?|tour|route|next|paradas?|arr[eê]ts?)\b/) { return true }
        // A word from another stop's name, unless this stop talks about it too.
        let names = Ranking.stems(of: (tour.stops + inside.flatMap(\.stops)).filter { $0.id != stop.id }.map(\.title).joined(separator: " "))
        let here = Ranking.stems(of: ([stop.title, stop.text, stop.directions] + (stop.sources ?? []).map { "\($0.title) \($0.notes ?? "")" }).joined(separator: " "))
        return !Ranking.stems(of: question).intersection(names).subtracting(here).isEmpty
    }

    /// Everything on the phone about this tour, a paragraph or so at a time.
    var library: [Passage] {
        var result: [Passage] = []
        for tour in [tour] + inside {
            result += Self.chunks(tour.summary).map { Passage(text: $0, origin: .tour(tour.title)) }
            result += notes(tour.sources)
            for (i, stop) in tour.stops.enumerated() {
                let origin = Passage.Origin.stop(tour: tour.id, number: i + 1, title: stop.title)
                if !stop.directions.isEmpty { result.append(Passage(text: "\(i == 0 ? "How to find" : "How to get from stop \(i) to") stop \(i + 1), \(stop.title): \(stop.directions)", origin: origin)) }
                let points = stop.images.flatMap(\.points).map { "\($0.label). \($0.text ?? "")" }
                result += Self.chunks(([stop.text] + points).joined(separator: "\n\n")).map { Passage(text: $0, origin: origin) }
                result += notes(stop.sources)
            }
        }
        return result
    }

    private func notes(_ sources: [Source]?) -> [Passage] {
        (sources ?? []).flatMap { source in Self.chunks(source.notes ?? "").map { Passage(text: $0, origin: .source(source, opened: false)) } }
    }

    static func chunks(_ text: String) -> [String] {
        var result: [String] = []
        for paragraph in text.spoken.components(separatedBy: "\n\n").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !paragraph.isEmpty {
            if let last = result.last, last.count + paragraph.count < 500 { result[result.count - 1] = last + " " + paragraph } else { result.append(paragraph) }
        }
        return result
    }

    // MARK: Pages

    /// This stop's sources first, then whichever others the question seems to be about.
    private func pages(for topic: String, isElsewhere: Bool) -> [Source] {
        let others = ((tour.sources ?? []) + tour.stops.flatMap { $0.sources ?? [] } + inside.flatMap { $0.stops.flatMap { $0.sources ?? [] } })
        let passages = others.map { Passage(text: "\($0.title) \($0.notes ?? "")", origin: .source($0, opened: false)) }
        let scores = Ranking(passages).scores(for: topic)
        let local = isElsewhere ? [] : Set((stop.sources ?? []).map(\.url))
        let ranked = others.indices.map { (others[$0], scores[$0] + (local.contains(others[$0].url) ? 100 : 0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
        return (ranked.isEmpty ? (stop.sources ?? []) + (tour.sources ?? []) : ranked).reduce(into: []) { list, source in if !list.contains(where: { $0.url == source.url }) { list.append(source) } }
    }

    private func read(_ source: Source, for topic: String, characters: Int) async throws -> [Passage] {
        let page = try await WebPage.paragraphs(of: source.url)
        let words = await searchWords(for: topic, on: page)
        return Ranking(page.map { Passage(text: $0, origin: .source(source, opened: true)) }).best(for: "\(topic) \(words)", characters: characters)
    }

    /// What to look for on a page, which may not be in the visitor's language.
    private func searchWords(for topic: String, on page: [String]) async -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(page.joined(separator: " ").prefix(4000).description)
        let language = recognizer.dominantLanguage.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0.rawValue) } ?? "English"
        let session = LanguageModelSession(model: Self.model, instructions: "You help search a web page written in \(language). Reply only with six to ten single \(language) words that the answer to the question would probably contain, separated by commas.")
        var options = GenerationOptions()
        options.maximumResponseTokens = 60
        let reply = try? await session.respond(to: "About \(stop.title): \(topic)", options: options).content
        return reply ?? ""
    }

    // MARK: The model

    /// Nil if the passages don't hold the answer.
    private func reply(to question: String, after earlier: (question: String, answer: String)?, from passages: [Passage], isWide: Bool = false, step: (Step) -> Void) async throws -> String? {
        let number = (tour.stops.firstIndex { $0.id == stop.id } ?? 0) + 1
        let instructions = """
            You are a friendly tour guide answering a visitor's question. Use only the facts in NOTES. Never add facts of your own and never guess.
            Answer in one to three short spoken sentences, in the language of the question. Don't mention the notes.
            If NOTES don't answer the question, reply with exactly: \(Self.missing)\(isWide ? "\nIf the answer is about a different stop, name that stop." : "")
            """
        let session = LanguageModelSession(model: Self.model, instructions: instructions)
        var prompt = "Today is \(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "en_GB")))).\nThe visitor is at stop \(number) of \(tour.stops.count), \(stop.title), on the tour \(tour.title).\n\nNOTES\n"
        for passage in passages { prompt += "\(Self.label(passage.origin)): \(passage.text)\n\n" }
        if let earlier { prompt += "EARLIER\nVisitor: \(earlier.question)\nGuide: \(earlier.answer.prefix(400))\n\n" }
        prompt += "QUESTION\n\(isWide ? "" : "About \(stop.title): ")\(question)"
        var options = GenerationOptions()
        options.temperature = 0 // the likeliest words, not the liveliest
        var text = ""
        do {
            for try await part in session.streamResponse(to: prompt, options: options) {
                text = part.content
                if !Self.missing.hasPrefix(text.prefix(Self.missing.count).uppercased()) { step(.writing(text)) }
            }
        } catch where Self.problem(error) == .other && !Task.isCancelled {
            // The phone can be briefly short of room for the model. It usually works a moment later.
            try await Task.sleep(for: .seconds(1))
            text = try await LanguageModelSession(model: Self.model, instructions: instructions).respond(to: prompt, options: options).content
        }
        try Task.checkCancellation()
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.contains(/(?i)\bnot? found\b/) || !Self.isGrounded(text, in: prompt) ? nil : text
    }

    private static func label(_ origin: Passage.Origin) -> String {
        switch origin {
        case .tour(let title): title
        case .stop(_, let number, let title): "Stop \(number), \(title)"
        case .source(let source, _): source.title
        }
    }

    /// Every figure in an answer has to come from what the model was given. It's where a small model slips most.
    static func isGrounded(_ answer: String, in given: String) -> Bool {
        func figures(_ text: String) -> Set<String> {
            Set(text.replacing(/(\d)[,.\s](\d{3})\b/) { "\($0.output.1)\($0.output.2)" }.matches(of: /\d+/).map { String($0.output) })
        }
        let words = given.lowercased()
        return figures(answer).subtracting(figures(given)).allSatisfy { figure in
            // "12" is fine if the notes say "twelve" or "twelfth".
            guard let n = Int(figure), n < 100 else { return false }
            return [NumberFormatter.Style.spellOut, .ordinal].contains { style in
                let f = NumberFormatter()
                f.locale = Locale(identifier: "en")
                f.numberStyle = style
                if style == .ordinal { f.numberStyle = .spellOut; f.setValue("%spellout-ordinal", forKey: "defaultRuleSet") }
                return f.string(from: n as NSNumber).map(words.contains) ?? false
            }
        }
    }

    /// Credits the passages that share the most with the answer.
    private func finish(_ text: String, _ passages: [Passage]) -> Answer {
        let scores = Ranking(passages).scores(for: text)
        let top = scores.max() ?? 0
        let origins = passages.indices.filter { scores[$0] > 0 && scores[$0] >= top * 0.6 }.sorted { scores[$0] > scores[$1] }.map { passages[$0].origin }
        return Answer(text: text, origins: Array(origins.reduce(into: []) { if !$0.map(\.key).contains($1.key) { $0.append($1) } }.prefix(3)))
    }

    // MARK: When it can't

    enum Problem { case tooLong, refused, language, other }

    static func problem(_ error: any Error) -> Problem {
        if #available(iOS 27, macOS 27, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return .tooLong
            case .guardrailViolation, .refusal: return .refused
            case .unsupportedLanguageOrLocale: return .language
            default: return .other
            }
        }
        // What iOS 26 reports.
        switch error as? LanguageModelSession.GenerationError {
        case .exceededContextWindowSize: return .tooLong
        case .guardrailViolation, .refusal: return .refused
        case .unsupportedLanguageOrLocale: return .language
        default: return .other
        }
    }

    enum Availability { case ready, turnedOff, downloading, unsupported }

    static var availability: Availability {
        #if DEBUG
        // Shows the other states in a simulator, which borrows the Mac's model.
        switch ProcessInfo.processInfo.environment["TG_MODEL"] {
        case "off": return .turnedOff
        case "downloading": return .downloading
        case "none": return .unsupported
        default: break
        }
        #endif
        return switch model.availability {
        case .available: .ready
        case .unavailable(.appleIntelligenceNotEnabled): .turnedOff
        case .unavailable(.modelNotReady): .downloading
        case .unavailable: .unsupported
        }
    }

    /// Loads the model early, so the first answer comes sooner.
    static func warmUp() { if availability == .ready { LanguageModelSession(model: model).prewarm() } }
}
