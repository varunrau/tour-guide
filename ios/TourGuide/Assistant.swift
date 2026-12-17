import Foundation
import FoundationModels
import NaturalLanguage
import Vision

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
        /// True if it only says what the visitor's photo shows, as the tour doesn't mention it.
        var isFromPhoto = false
    }
    enum Step { case thinking, looking, reading(Source), writing(String) }
    /// The visitor's photo, and what the phone could make out in it.
    private struct Sight {
        let photo: CGImage, words: String
        /// What it shows, once that's been found on the tour.
        var subject: String?
    }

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
    ///   - photo: What the visitor is pointing at. It never leaves the phone.
    ///   - lookUp: Opens the source pages whether or not they seem needed.
    func answer(_ question: String, about photo: CGImage? = nil, after earlier: (question: String, answer: String)? = nil, lookUp: Bool = false, step: (Step) -> Void = { _ in }) async throws -> Answer {
        guard let photo else { step(.thinking); return try await answer(question, seeing: nil, after: earlier, lookUp: lookUp, step: step) }
        step(.looking)
        var sight = await look(at: photo)
        // A photo by itself asks what it shows.
        if question.isEmpty { return try await answer("", seeing: sight, after: earlier, lookUp: lookUp, step: step) }
        // Asked both at once, the model describes the picture and forgets the question. So first find what it shows.
        let place = try await answer("", seeing: sight, after: nil, lookUp: false, step: { _ in })
        if place.isFromPhoto, !lookUp { return try await describe(sight, for: question, step: step) }
        if !place.isFromPhoto { sight.subject = place.text }
        return try await answer(question, seeing: sight, after: earlier, lookUp: lookUp, step: step)
    }

    private func answer(_ question: String, seeing sight: Sight?, after earlier: (question: String, answer: String)?, lookUp: Bool, step: (Step) -> Void) async throws -> Answer {
        let isBare = question.isEmpty
        let question = isBare ? "What is this?" : question
        // Tokens are about four characters. Leaves over half of the model's memory for instructions, pages and the answer.
        var room = min(max(memory, 4096), 8192) * 4 * 3 / 10
        let known = library
        let here = known.indices.filter { isHere(known[$0].origin) }
        while true {
            let topic = [question, earlier?.question ?? "", sight?.words ?? "", sight?.subject ?? ""].joined(separator: " ")
            let ranking = Ranking(known)
            var passages = here.map { known[$0] }
            do {
                if !lookUp {
                    // This stop by itself first, or facts about another place get mixed in.
                    if passages.reduce(0, { $0 + $1.text.count }) < room,
                       let text = try await reply(to: question, about: sight, after: earlier, from: passages, step: step) { return finish(text, passages) }
                    passages = ranking.best(for: topic, characters: room) { here.contains($0) }
                    if let text = try await reply(to: question, about: sight, after: earlier, from: passages, isWide: true, step: step) { return finish(text, passages) }
                }
                // Only opens pages for a photo if there's a question to look for.
                guard isOnline, lookUp || !isBare else {
                    if let sight { return try await describe(sight, for: question, step: step) }
                    return Answer(text: "", origins: [], isKnown: false)
                }
                var opened: [Source] = [], isCutOff = false
                for source in pages(for: topic).prefix(2) {
                    step(.reading(source))
                    let found: [Passage]
                    do { found = try await read(source, for: topic, characters: room / 3) } catch { isCutOff = true; continue }
                    opened.append(source)
                    if found.isEmpty { continue }
                    passages = ranking.best(for: topic, characters: room / 3) { here.contains($0) } + found
                    step(.thinking)
                    let isLocal = stop.sources?.contains { $0.url == source.url } == true
                    if let text = try await reply(to: question, about: sight, after: earlier, from: passages, isWide: !isLocal, step: step) {
                        var answer = finish(text, passages)
                        answer.opened = opened
                        return answer
                    }
                }
                try Task.checkCancellation()
                if let sight {
                    var answer = try await describe(sight, for: question, step: step)
                    (answer.opened, answer.isCutOff) = (opened, isCutOff)
                    return answer
                }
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

    /// Everything on the phone about this tour, a paragraph or so at a time.
    var library: [Passage] {
        var result: [Passage] = []
        for tour in [tour] + inside {
            result += Self.chunks(tour.summary).map { Passage(text: $0, origin: .tour(tour.title)) }
            result += notes(tour.sources)
            result += (tour.tips ?? []).map { Passage(text: "\($0.title): \($0.text)", origin: .tour(tour.title)) }
            result += (tour.restaurants ?? []).map { Passage(text: "A place to eat: \($0.name). \($0.note ?? "")", origin: .tour(tour.title)) }
            for (i, stop) in tour.stops.enumerated() {
                let origin = Passage.Origin.stop(tour: tour.id, number: i + 1, title: stop.title)
                if !stop.directions.isEmpty { result.append(Passage(text: "\(i == 0 ? "How to find" : "How to get from stop \(i) to") stop \(i + 1), \(stop.title): \(stop.directions)", origin: origin)) }
                let points = stop.images.flatMap(\.points).map { "\($0.label). \($0.text ?? "")" }
                result += Self.chunks(([stop.text] + points).joined(separator: "\n\n")).map { Passage(text: $0, origin: origin) }
                let captions = stop.images.map(\.caption).filter { !$0.isEmpty }
                if !captions.isEmpty { result.append(Passage(text: "Things to see here: \(captions.joined(separator: "; ")).", origin: origin)) }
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
    private func pages(for topic: String) -> [Source] {
        let others = ((tour.sources ?? []) + tour.stops.flatMap { $0.sources ?? [] } + inside.flatMap { $0.stops.flatMap { $0.sources ?? [] } })
        let passages = others.map { Passage(text: "\($0.title) \($0.notes ?? "")", origin: .source($0, opened: false)) }
        let scores = Ranking(passages).scores(for: topic)
        let local = Set((stop.sources ?? []).map(\.url))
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

    // MARK: Photos

    /// Only newer models can see.
    static var canSee: Bool {
        if #available(iOS 27, macOS 27, *) { model.capabilities.contains(.vision) } else { false }
    }

    /// Reads any writing with Vision, which is much better at it than the model.
    private func look(at photo: CGImage) async -> Sight {
        var request = RecognizeTextRequest()
        request.automaticallyDetectsLanguage = true
        let lines = (try? await request.perform(on: photo)) ?? []
        let words = lines.compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.4 }.map(\.string).joined(separator: "\n").prefix(1200)
        return Sight(photo: photo, words: String(words))
    }

    /// For when the tour has nothing on what's in a photo.
    private func describe(_ sight: Sight, for question: String, step: (Step) -> Void) async throws -> Answer {
        let text = try await respond("\(sight.words.isEmpty ? "" : "WRITING IN THE PHOTO\n\(sight.words)\n\n")QUESTION\n\(question)", as: """
            You help a visitor with a photo they took. Say what can be seen in it, in one or two short sentences, in the language of the question.
            Never name a person, artist, building or date unless it is in WRITING IN THE PHOTO. If asked what the writing says, translate it. If the photo can't answer the question, say so and say what it shows.
            """, seeing: sight.photo, step: step)
        return Answer(text: text, origins: [], isFromPhoto: true)
    }

    private func respond(_ prompt: String, as instructions: String, seeing photo: CGImage?, step: (Step) -> Void = { _ in }) async throws -> String {
        var options = GenerationOptions()
        options.temperature = 0 // the likeliest words, not the liveliest
        func session() -> LanguageModelSession { LanguageModelSession(model: Self.model, instructions: instructions) }
        func ask(_ session: LanguageModelSession) -> LanguageModelSession.ResponseStream<String> {
            if #available(iOS 27, macOS 27, *), let photo { session.streamResponse(options: options) { prompt; Attachment(photo) } } else { session.streamResponse(to: prompt, options: options) }
        }
        var text = ""
        do {
            for try await part in ask(session()) {
                text = part.content
                if !Self.missing.hasPrefix(text.prefix(Self.missing.count).uppercased()) { step(.writing(text)) }
            }
        } catch where Self.problem(error) == .other && !Task.isCancelled {
            // The phone can be briefly short of room for the model. It usually works a moment later.
            try await Task.sleep(for: .seconds(1))
            for try await part in ask(session()) { text = part.content }
        }
        try Task.checkCancellation()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: The model

    /// Nil if the passages don't hold the answer.
    private func reply(to question: String, about sight: Sight?, after earlier: (question: String, answer: String)?, from passages: [Passage], isWide: Bool = false, step: (Step) -> Void) async throws -> String? {
        let number = (tour.stops.firstIndex { $0.id == stop.id } ?? 0) + 1
        let instructions = """
            You are a friendly tour guide answering a visitor's question. Use only the facts in NOTES. Never add facts of your own and never guess.
            Answer in one to three short spoken sentences, in the language of the question. Don't mention the notes.
            \(sight == nil || sight?.subject != nil ? "" : "The visitor took the photo here, so it most likely shows something at this stop. Work out which thing in NOTES it shows and answer about that thing. The photo is only for telling what they mean: take every count, name, date and fact from NOTES, and never compare the two.\n")If NOTES don't \(sight == nil || sight?.subject != nil ? "answer the question" : "mention what the photo shows"), reply with exactly: \(Self.missing)\(isWide ? "\nIf the answer is about a different stop, name that stop." : "")
            """
        let next = tour.stops.dropFirst(number).first.map { "The next stop is stop \(number + 1), \($0.title).\($0.directions.isEmpty ? "" : " To get there: \($0.directions)")" } ?? "This is the last stop."
        var prompt = "Today is \(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "en_GB")))).\nThe visitor is at stop \(number) of \(tour.stops.count), \(stop.title), on the tour \(tour.title).\n\(next)\n\nNOTES\n"
        for passage in passages { prompt += "\(Self.label(passage.origin)): \(passage.text)\n\n" }
        if let earlier { prompt += "EARLIER\nVisitor: \(earlier.question)\nGuide: \(earlier.answer.prefix(400))\n\n" }
        if let sight {
            if let subject = sight.subject { prompt += "WHAT THE VISITOR IS POINTING AT\n\(subject)\n" }
            if !sight.words.isEmpty { prompt += "WRITING IN THE PHOTO, read by a machine: \(sight.words)\nIf asked what it says, translate only that writing.\n" }
            prompt += "\n"
        }
        prompt += "QUESTION\n\(isWide ? "" : "About \(stop.title): ")\(question)"
        let text = try await respond(prompt, as: instructions, seeing: sight?.subject != nil ? nil : sight?.photo, step: step)
        return text.isEmpty || text.contains(/(?i)\bnot? found\b/) ? nil : text
    }

    private static func label(_ origin: Passage.Origin) -> String {
        switch origin {
        case .tour(let title): title
        case .stop(_, let number, let title): "Stop \(number), \(title)"
        case .source(let source, _): source.title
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
