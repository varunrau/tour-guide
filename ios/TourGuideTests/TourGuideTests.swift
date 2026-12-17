import FoundationModels
import AVFoundation
import Testing
@testable import TourGuide

struct TourGuideTests {
    @Test func translates() throws {
        let json = #"""
        {"id":"t","title":"Bridge","summary":"A walk.","place":"Seville","author":null,"revision":1,"updated_at":0,"is_owner":false,"anyone_can_edit":false,
         "share_url":"https://tours.varunrau.com/t/t","cover_media_id":null,"language":"en","media":[],
         "translations":[{"language":"es","title":"El puente","stops":[{"stop_id":"a","title":"El puente","text":"Mira."}],"captions":[{"media_id":"p","caption":"Los arcos"}]}],
         "stops":[{"id":"a","title":"The bridge","text":"Look.","directions":"","lat":1,"lng":2,"media":[
            {"id":"p","kind":"image","mime":"image/png","size":1,"caption":"The arches","credit":"","url":"https://x.example/p"},
            {"id":"en","kind":"audio","mime":"audio/mpeg","size":1,"caption":"","credit":"","url":"https://x.example/en"},
            {"id":"es","kind":"audio","mime":"audio/mpeg","size":1,"caption":"","credit":"","url":"https://x.example/es","language":"es"}]},
          {"id":"b","title":"The river","text":"Water.","directions":"","lat":1,"lng":2,"media":[]}]}
        """#
        let tour = try JSONDecoder.api.decode(Tour.self, from: Data(json.utf8))
        let es = tour.translated(to: "es")
        #expect(es.title == "El puente" && es.summary == "A walk." && es.stops[0].text == "Mira." && es.stops[1].title == "The river")
        #expect(es.stops[0].media.map(\.id) == ["p", "es"] && es.stops[0].images[0].caption == "Los arcos")
        #expect(tour.translated(to: nil).stops[0].media.map(\.id) == ["p", "en"])
        #expect(tour.preferredLanguage(from: ["es-MX", "en"]) == "es")
        #expect(tour.preferredLanguage(from: ["en-GB", "es"]) == nil)
        #expect(tour.preferredLanguage(from: ["fr"]) == nil)
        #expect(languageName("es") == "Español")
    }

    @Test func placesPhotosInTheText() throws {
        let json = #"""
        {"id":"a","title":"Arch","text":"One.\n\nTwo.","directions":"","lat":1,"lng":2,"media":[
          {"id":"top","kind":"image","mime":"image/png","size":1,"caption":"","credit":"","url":"https://x.example/1"},
          {"id":"mid","kind":"image","mime":"image/png","size":1,"caption":"","credit":"","url":"https://x.example/2","after_paragraph":1},
          {"id":"far","kind":"image","mime":"image/png","size":1,"caption":"","credit":"","url":"https://x.example/3","after_paragraph":9}]}
        """#
        let stop = try JSONDecoder.api.decode(Stop.self, from: Data(json.utf8))
        #expect(stop.gallery.map(\.id) == ["top"])
        #expect(stop.photos(after: 1, of: 2).map(\.id) == ["mid"])
        #expect(stop.photos(after: 2, of: 2).map(\.id) == ["far"])
    }

    @Test func namesSpeeds() {
        #expect(AudioGuide.rates.map(speed) == ["0.75×", "1×", "1.25×", "1.5×", "2×"])
    }

    @Test func readsTheWeek() async throws {
        let forecast = try await Forecast.load(at: .init(latitude: 51.503, longitude: -0.134))
        #expect(forecast.timezone == "Europe/London")
        #expect(forecast.daily.time.count == 7 && forecast.hourly.time.count == 7 * 24)
        #expect(Conditions(code: 0, isDay: false).symbol == "moon.stars.fill" && Conditions(code: 95).name == "Thunderstorms")
    }

    @Test func readsOnlyTourLinks() throws {
        func id(_ s: String) -> String? { tourID(from: URL(string: s)!) }
        #expect(id("https://tours.varunrau.com/t/abc123") == "abc123")
        #expect(id("tourguide://t/abc123") == "abc123")
        #expect(id("https://example.com/t/abc123") == nil)
        #expect(id("https://tours.varunrau.com/docs") == nil)
        #expect(id("https://tours.varunrau.com/t/..%2Fx") == nil)
    }

    @Test func decodesServerTour() throws {
        let json = #"{"id":"t","title":"T","summary":"","place":"","author":null,"revision":3,"updated_at":1,"is_owner":false,"anyone_can_edit":true,"share_url":"https://x.test/t/t","cover_media_id":"m","media":[],"stops":[{"id":"s","title":"S","text":"Hi **there**","directions":"","lat":51.5,"lng":-0.1,"media":[{"id":"m","stop_id":"s","kind":"image","mime":"image/jpeg","size":9,"caption":"","credit":"","url":"https://x.test/m"}]}]}"#
        let tour = try JSONDecoder.api.decode(Tour.self, from: Data(json.utf8))
        #expect(tour.cover?.fileName == "m.jpg")
        #expect(tour.stops[0].text.spoken == "Hi there")
        // What's written to disk has to read back the same, or offline tours break.
        #expect(try JSONDecoder.api.decode(Tour.self, from: JSONEncoder.api.encode(tour)) == tour)
    }

    @Test func readsPhotoLayoutsAndPoints() throws {
        func stop(_ extra: String) throws -> Stop {
            try JSONDecoder.api.decode(Stop.self, from: Data(#"{"id":"s","title":"S","text":"","directions":"","lat":0,"lng":0,"media":[]\#(extra)}"#.utf8))
        }
        #expect(try stop("").layout == .carousel) // saved by an older version of the app
        #expect(try stop(#","photo_layout":"grid""#).layout == .grid)
        #expect(try stop(#","photo_layout":"hologram""#).layout == .carousel)
    }

    @Test func splitsTextForFollowing() {
        let text = SpokenText("It opened in *2011*. People said: **Las Setas**!\n\nSee [the market](https://example.com/a b) \u{201C}now.\u{201D} Then go")
        #expect(text.words.map(\.plain).prefix(9) == ["It", "opened", "in", "2011.", "People", "said:", "Las", "Setas!", "See"])
        #expect(text.paragraphs.count == 2 && text.paragraphs[0] == 0..<8)
        #expect(text.sentences.prefix(2) == [0..<4, 4..<8])
        #expect(text.sentences.last?.upperBound == text.words.count) // an unfinished sentence still counts
        #expect(text.sentence(containing: 5) == 4..<8)
        #expect(SpokenText("").words.isEmpty)
    }

    @Test func findsTheWordBeingSpoken() {
        let times = [0.5, 1, 1, 2]
        #expect(SpokenText.word(at: 0.2, in: times) == nil)
        #expect(SpokenText.word(at: 0.5, in: times) == 0)
        #expect(SpokenText.word(at: 1.4, in: times) == 2)
        #expect(SpokenText.word(at: 99, in: times) == 3)
    }

    @Test func estimatesWordTimesFromPauses() throws {
        // Two sentences of equal length, with a long pause between them that starts later than halfway.
        let text = SpokenText("One two three four. Five six nine ten.")
        let times = try #require(WordTiming.estimate(text, pauses: [.init(start: 2, end: 3)], length: 4.6))
        #expect(times.count == 8 && times == times.sorted())
        #expect(times[0] == 0 && abs(times[4] - 3) < 0.05, "The second sentence starts after the pause")
        #expect(times[3] < 2)
        // Far too long or short to be this text read aloud.
        #expect(WordTiming.estimate(text, pauses: [], length: 60) == nil)
        #expect(WordTiming.estimate(text, pauses: [], length: 0.5) == nil)
    }

    @Test func readsToursInsideTours() throws {
        func tour(_ stops: String) throws -> Tour {
            try JSONDecoder.api.decode(Tour.self, from: Data(#"{"id":"t","title":"T","summary":"","place":"","author":null,"revision":1,"updated_at":1,"is_owner":false,"anyone_can_edit":true,"share_url":"https://x.test/t/t","cover_media_id":null,"media":[],"stops":[\#(stops)]}"#.utf8))
        }
        func stop(_ id: String, _ lat: Double, _ detail: String) -> String {
            #"{"id":"\#(id)","title":"","text":"","directions":"","lat":\#(lat),"lng":0,"media":[{"id":"a","kind":"audio","mime":"audio/mp4","size":1,"caption":"","credit":"","url":"https://x.test/a","word_times":[0,0.5]}],"detail_tour":\#(detail)}"#
        }
        let inner = #"{"id":"d","title":"D","stop_count":1,"cover_media_id":null,"share_url":"https://x.test/t/d"}"#
        let outer = try tour([stop("1", 1, inner), stop("2", 2, "null"), stop("3", 3, inner)].joined(separator: ","))
        #expect(outer.detailIDs == ["d"])
        #expect(outer.stops[0].detailTour?.length == "1 stop" && outer.stops[1].detailTour == nil)
        #expect(outer.stops[0].media[0].wordTimes == [0, 0.5])
        #expect(try JSONDecoder.api.decode(Tour.self, from: JSONEncoder.api.encode(outer)) == outer)
        #expect(!outer.isInOnePlace)
        #expect(try tour([stop("1", 1, "null"), stop("2", 1, "null")].joined(separator: ",")).isInOnePlace) // one painting
    }

    @Test func keepsAccentColorsReadable() throws {
        let green = try #require(RGB(hex: "#0B6E5B"))
        #expect(green.readable(dark: false) == green) // already fine, so left alone
        for hex in ["#FFFF00", "#000000", "#FFFFFF", "#B5472F"] {
            let color = try #require(RGB(hex: hex))
            #expect(1.05 / (color.readable(dark: false).luminance + 0.05) >= 5)
            #expect((color.readable(dark: true).luminance + 0.05) / 0.05 >= 7)
        }
        #expect(RGB(hex: "red") == nil)
    }

    @Test func keepsPointsInPlaceWhenPhotosAreCropped() {
        let wide = CGSize(width: 200, height: 100), square = CGSize(width: 100, height: 100)
        func at(_ x: Double, _ y: Double) -> CGPoint { PointOverlay.position(of: Annotation(x: x, y: y, label: ""), imageSize: wide, in: square) }
        #expect(at(0.5, 0.5) == CGPoint(x: 50, y: 50))
        #expect(at(0.25, 1) == CGPoint(x: 0, y: 100)) // the left quarter is cropped away
        #expect(at(0, 0).x == -50)
    }

    private func stop(_ text: String) -> Stop { Stop(id: "s", title: "S", text: text, directions: "", lat: 0, lng: 0, media: []) }

    @Test func narratesOnlyEnglishStopsWithoutVoiceNotes() {
        #expect(Narrator.canRead(stop("Look across the valley. That long line of **red towers** is the Alhambra.")))
        #expect(!Narrator.canRead(stop("Mira al otro lado del valle. Esa larga línea de torres rojas es la Alhambra.")))
        #expect(!Narrator.canRead(stop("")))
    }

    @Test func recordsNarrationWithBundledVoice() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let url = try await Narrator().recording(for: stop("Welcome to the *Alhambra*.\n\nIt was finished in 1391."), in: folder)
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        #expect((2...12).contains(seconds))
    }

    /// Downloads the live sample tour, then reads it back with a fresh store, as after a restart with no signal.
    @Test func downloadsWholeTourForOffline() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let store = Store(root: root, token: nil)
        try await store.load(API.sampleTourID)
        await store.download(API.sampleTourID)
        #expect(store.downloads[API.sampleTourID] == nil)
        let later = Store(root: root, token: nil)
        let tour = try #require(later.tours[API.sampleTourID])
        #expect(later.downloaded[tour.id] == tour.revision)
        #expect(!tour.allMedia.isEmpty && tour.allMedia.allSatisfy { later.url(for: $0, in: tour.id).isFileURL })
        for media in tour.allMedia {
            let size = try FileManager.default.attributesOfItem(atPath: later.url(for: media, in: tour.id).path)[.size] as? Int
            #expect(size == media.size)
        }
        let map = try #require(await later.basemap(tour.id))
        #expect(map.areas[.building, default: []].count > 50 && map.lines[.road, default: []].count > 50)
        #expect(map.labels.contains { $0.name == "Buckingham Palace Road" })
    }

    @Test func updatesDownloadsOnlyBetweenTours() async throws {
        let id = API.sampleTourID, root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let first = Store(root: root, token: nil)
        try await first.load(id)
        await first.download(id)
        let newest = try #require(first.downloaded[id])
        // Make the copy on this phone look like an older version.
        try Data("\(newest - 1)".utf8).write(to: root.appending(path: "\(id)/downloaded.json"))
        let store = Store(root: root, token: nil)
        store.startTouring()
        try await store.load(id)
        #expect(store.updateAvailable(id))
        await store.updateDownloads()
        #expect(store.downloaded[id] == newest - 1, "A tour shouldn't change while someone is following it")
        store.stopTouring()
        await store.updateDownloads()
        while store.downloads[id] != nil { try await Task.sleep(for: .milliseconds(50)) } // closing the stop may have started it already
        #expect(store.downloaded[id] == newest && !store.updateAvailable(id))
    }

    @Test func noticesToursMissingFromADownload() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        func save(_ id: String, inside: String?) throws {
            let detail = inside.map { #"{"id":"\#($0)","title":"","stop_count":1,"cover_media_id":null}"# } ?? "null"
            let json = #"{"id":"\#(id)","title":"","summary":"","place":"","author":null,"revision":1,"updated_at":1,"is_owner":false,"anyone_can_edit":true,"share_url":"https://x.test/t/t","cover_media_id":null,"media":[],"stops":[{"id":"s","title":"","text":"","directions":"","lat":0,"lng":0,"media":[],"detail_tour":\#(detail)}]}"#
            let folder = root.appending(path: id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(json.utf8).write(to: folder.appending(path: "tour.json"))
            try Data("1".utf8).write(to: folder.appending(path: "downloaded.json"))
        }
        // A museum holds a room, which holds a painting.
        try save("museum", inside: "room")
        let tour = try JSONDecoder.api.decode(Tour.self, from: Data(contentsOf: root.appending(path: "museum/tour.json")))
        try JSONEncoder.api.encode([tour.listing]).write(to: root.appending(path: "library.json"))
        #expect(!Store(root: root, token: nil).hasToursInside("museum"))
        try save("room", inside: "painting")
        #expect(!Store(root: root, token: nil).hasToursInside("museum"))
        try save("painting", inside: nil)
        let store = Store(root: root, token: nil)
        #expect(store.hasToursInside("museum") && store.isPartOfDownload("painting") && !store.isPartOfDownload("museum"))
        store.removeDownload("museum")
        #expect(store.downloaded.isEmpty)
    }

    @Test func readsWebPages() {
        let html = #"""
            <!DOCTYPE html><html><head><title>T</title><style>p{}</style><script>if (a<b) {"</p>"}</script></head><body><nav>Menu</nav>
            <h2>Opening hours</h2><table><tr><td>Monday</td><td data-x="a > b">9:00 &ndash; 15:00</td></tr></table>
            <p>It cost &euro;16 &amp; was <b>caf&#233;</b>-like.<sup>[1]</sup></p></body></html>
            """#
        let text = WebPage.paragraphs(html: html).joined(separator: "\n")
        #expect(text.contains("Opening hours; Monday 9:00 – 15:00"))
        #expect(text.contains("It cost €16 & was café -like."))
        #expect(!text.contains("Menu") && !text.contains("<") && !text.contains("a > b"))
        let long = WebPage.paragraphs(html: "<p>" + String(repeating: "This is a sentence about a tower. ", count: 100) + "</p>")
        #expect(long.count > 4 && long.allSatisfy { $0.count < 900 })
    }

    @Test func findsWhatAQuestionIsAbout() {
        let passages = ["The tower was designed by Ana Ruiz.", "Lunch is served at noon in the café.", "El jardín tiene naranjos."].map { Passage(text: $0, origin: .tour("T")) }
        let ranking = Ranking(passages)
        #expect(ranking.best(for: "Who was the designer?", characters: 100).map(\.text) == [passages[0].text])
        #expect(ranking.best(for: "jardin", characters: 100).map(\.text) == [passages[2].text])
        #expect(ranking.best(for: "jardin", characters: 5).isEmpty)
        #expect(ranking.best(for: "jardin", characters: 100) { $0 == 1 }.count == 2)
    }

    /// Needs Apple Intelligence on the Mac that runs the simulator.
    @Test(.enabled(if: SystemLanguageModel.default.isAvailable)) func answersFromTheTourAndItsSources() async throws {
        let store = Store(root: URL.temporaryDirectory.appending(path: UUID().uuidString), token: nil)
        try await store.load(API.sampleTourID)
        let tour = try #require(store.tours[API.sampleTourID])
        #expect(tour.stops.allSatisfy { $0.sources?.isEmpty == false })
        let pelicans = try await Assistant(tour: tour, stop: tour.stops[0], isOnline: false).answer("Who gave the park its first pelicans?")
        #expect(pelicans.text.contains("Russia"))
        guard case .stop(_, 1, _) = pelicans.origins.first else { Issue.record("It should credit the stop"); return }
        let coach = try await Assistant(tour: tour, stop: tour.stops[5], isOnline: false).answer("Who painted the gold coach?")
        #expect(coach.text.contains("Cipriani")) // only in the notes
        let unknown = try await Assistant(tour: tour, stop: tour.stops[0], isOnline: false).answer("What is the capital of Mongolia?")
        #expect(!unknown.isKnown && unknown.opened.isEmpty)
    }

    @Test func limitsMapTilesForLargeTours() {
        func stop(_ lat: Double, _ lng: Double) -> Stop { Stop(id: "", title: "", text: "", directions: "", lat: lat, lng: lng, media: []) }
        #expect(Basemap.tiles(for: []).isEmpty)
        #expect(Basemap.tiles(for: [stop(51.5, -0.14)]).allSatisfy { $0.z == 14 })
        #expect((1...16).contains(Basemap.tiles(for: [stop(51.5, -0.14), stop(40.7, -74)]).count))
        #expect((1...16).contains(Basemap.tiles(for: [stop(90, 180), stop(-90, -180)]).count))
    }

    @Test func rejectsDamagedTiles() {
        for bytes: [UInt8] in [[0x1A, 0xFF], [0x1A, 0x03, 0x12, 0x09], Array(repeating: 0xFF, count: 40)] {
            #expect(throws: (any Error).self) { try VectorTile.layers(in: Data(bytes)) }
        }
    }
}
