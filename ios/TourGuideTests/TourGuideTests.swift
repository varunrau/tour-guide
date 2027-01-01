import CoreLocation
import AVFoundation
import Testing
import SwiftUI
@testable import TourGuide

struct TourGuideTests {
    /// A missing one would only show as an error when someone taps it.
    @Test func everyAppIconIsInTheApp() {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any], alternates = icons?["CFBundleAlternateIcons"] as? [String: Any]
        for icon in AppIcon.allCases {
            #expect(UIImage(named: icon.preview) != nil, "\(icon.preview)")
            if let name = icon.alternate { #expect(alternates?[name] != nil, "\(name)") }
        }
    }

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
        #expect(stop.photos(after: 1, of: 2).map(\.id) == ["top", "mid"])
        #expect(stop.photos(after: 2, of: 2).map(\.id) == ["far"])
        #expect(stop.photos(after: 1, of: 0).count == 3, "With no text, every photo still shows")
    }

    @Test func namesSpeeds() {
        #expect(AudioGuide.rates.map(speed) == ["0.75×", "1×", "1.25×", "1.5×", "2×"])
    }

    @Test func readsOnlyTourLinks() throws {
        func id(_ s: String) -> String? { tourID(from: URL(string: s)!) }
        #expect(id("https://tours.varunrau.com/t/abc123") == "abc123")
        #expect(id("tourguide://t/abc123") == "abc123")
        #expect(id("https://example.com/t/abc123") == nil)
        #expect(id("https://tours.varunrau.com/docs") == nil)
        #expect(id("https://tours.varunrau.com/t/..%2Fx") == nil)
        #expect(id("https://tours.varunrau.com/t/abc123/s9") == "abc123")
        let stop = tourLink(from: URL(string: "tourguide://t/abc123/s9")!)
        #expect(stop?.tour == "abc123" && stop?.stop == "s9")
        #expect(tourLink(from: URL(string: "https://tours.varunrau.com/t/abc/s/x")!) == nil)
        #expect(claimCode(from: URL(string: "https://tours.varunrau.com/claim/Ab12")!) == "Ab12")
        #expect(claimCode(from: URL(string: "tourguide://claim/Ab12")!) == "Ab12")
        #expect(claimCode(from: URL(string: "https://tours.varunrau.com/t/Ab12")!) == nil)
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
        #expect(outer.stops[0].detailTour?.stopCount == 1 && outer.stops[1].detailTour == nil)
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
        await finish(store, API.sampleTourID)
        let later = Store(root: root, token: nil)
        let tour = try #require(later.tours[API.sampleTourID])
        #expect(later.downloaded[tour.id] == tour.revision)
        #expect(!tour.allMedia.isEmpty && tour.allMedia.allSatisfy { later.url(for: $0, in: tour.id).isFileURL })
        for media in tour.allMedia {
            let size = try FileManager.default.attributesOfItem(atPath: later.url(for: media, in: tour.id).path)[.size] as? Int
            #expect(size == media.size)
        }
        let map = try #require(await later.basemap(tour.id))
        let tiles = Basemap.tiles(for: tour.stops)
        #expect(map.zoom == 14 && tiles.allSatisfy { (try? Data(contentsOf: map.folder.appending(path: $0.fileName)).count) ?? 0 > 10_000 })
        // The offline map's style reads those tiles from the tour's folder, and its fonts from the app.
        let style = StreetStyle.style(for: map, color: .plain, dark: false)
        let source = try #require((style["sources"] as? [String: [String: Any]])?["map"]?["tiles"] as? [String])
        #expect(source == [map.folder.appending(path: "map-").absoluteString + "{z}-{x}-{y}.pbf"])
        let glyphs = try #require(style["glyphs"] as? String)
        #expect(FileManager.default.fileExists(atPath: URL(string: glyphs.replacing("{fontstack}/{range}", with: "Noto Sans Regular/0-255"))!.path(percentEncoded: false)))
    }

    @Test func updatesDownloadsOnlyBetweenTours() async throws {
        let id = API.sampleTourID, root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let first = Store(root: root, token: nil)
        try await first.load(id)
        await finish(first, id)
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

    @Test func noticesToursMissingFromADownload() async throws {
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
        #expect(store.hasToursInside("museum"))
        // Taking it out of the library takes the tours inside it too.
        try await store.remove(tour.listing)
        #expect(store.downloaded.isEmpty)
    }

    /// Downloads a tour, waiting for one the store may have started by itself.
    private func finish(_ store: Store, _ id: String) async {
        await store.download(id)
        while store.downloads[id] != nil { try? await Task.sleep(for: .milliseconds(50)) }
    }




    @Test func picksTheAppsLanguageForATour() {
        #expect(Locale.app(for: "es")?.identifier == "es")
        #expect(Locale.app(for: "ja-JP")?.identifier == "ja")
        #expect(Locale.app(for: "zh-Hans")?.identifier == "zh-Hans")
        #expect(Locale.app(for: "pt")?.identifier.hasPrefix("pt") == true)
        #expect(Locale.app(for: "ca") == nil) // no Catalan, so the phone's language stays
    }

    @Test func limitsMapTilesForLargeTours() {
        func stop(_ lat: Double, _ lng: Double) -> Stop { Stop(id: "", title: "", text: "", directions: "", lat: lat, lng: lng, media: []) }
        #expect(Basemap.tiles(for: []).isEmpty)
        #expect(Basemap.tiles(for: [stop(51.5, -0.14)]).allSatisfy { $0.z == 14 })
        #expect((1...16).contains(Basemap.tiles(for: [stop(51.5, -0.14), stop(40.7, -74)]).count))
        #expect((1...16).contains(Basemap.tiles(for: [stop(90, 180), stop(-90, -180)]).count))
    }

    // MARK: Tickets

    @Test func walksAlongStreets() {
        // An L of two streets that meet partway along one of them, and stops just off their ends.
        let lines = [(points: [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0)], cost: 1.0), (points: [CGPoint(x: 100, y: 0.4), CGPoint(x: 100, y: 100)], cost: 1.0)]
        let legs = StreetGraph.legs(through: [CGPoint(x: 0, y: 3), CGPoint(x: 103, y: 100), CGPoint(x: 100, y: 400)], on: lines, metersPerPoint: 2)
        #expect(legs.count == 2)
        #expect(legs[0].contains { hypot($0.x - 100, $0.y) < 1 }, "It should turn the corner rather than cut across")
        #expect(legs[1] == [CGPoint(x: 103, y: 100), CGPoint(x: 100, y: 400)], "Nothing leads there, so it goes straight")
    }

    @Test func readsVectorTiles() {
        func field(_ n: UInt8, _ body: [UInt8]) -> [UInt8] { [n << 3 | 2, UInt8(body.count)] + body }
        // A line from 1,1 right 10 and down 5, tagged class=path.
        let feature = field(2, [0, 0]) + [3 << 3, 2] + field(4, [9, 2, 2, 18, 20, 0, 0, 10])
        let layer = field(1, Array("transportation".utf8)) + field(2, feature) + field(3, Array("class".utf8)) + field(4, field(1, Array("path".utf8))) + [5 << 3, 100]
        let tile = Data(field(3, layer))
        var found = 0
        VectorTile.read(tile, layers: ["transportation"]) { layer, extent, feature in
            found += 1
            #expect(layer == "transportation" && extent == 100 && !feature.isArea && feature["class"] == "path")
            #expect(feature.lines == [[CGPoint(x: 1, y: 1), CGPoint(x: 11, y: 1), CGPoint(x: 11, y: 6)]])
        }
        #expect(found == 1)
        for length in 0..<tile.count { VectorTile.read(tile.prefix(length), layers: ["transportation"]) { _, _, _ in } } // cut short, it mustn't crash
    }

    @Test func marksStopsByProgress() {
        #expect((0..<4).map(TourProgress.at(2).mark) == [.been, .been, .here, .ahead])
        // Hardly begun, or done: nothing to pick up from, so every stop is drawn alike.
        for progress in [TourProgress.fresh, .at(0), .finished] {
            #expect(progress.here == nil && progress.stop == 0)
            #expect((0..<4).allSatisfy { progress.mark($0) == .ahead })
        }
    }

    @Test func putsTheWalkBackOnTheGround() throws {
        let stops = try JSONDecoder.api.decode([Stop].self, from: Data(#"[{"id":"0","title":"","text":"","directions":"","lat":51.5014,"lng":-0.1419,"media":[]},{"id":"1","title":"","text":"","directions":"","lat":51.5027,"lng":-0.1512,"media":[]}]"#.utf8))
        let map = PosterMap(stops: stops, frame: try #require(PosterMap.Frame(stops))) { _ in nil }
        let walk = map.walk(through: stops).flatMap { $0.map(PosterMap.Frame.place) }
        #expect(walk.count == 2)
        for (stop, place) in zip(stops, walk) { #expect(abs(stop.lat - place.lat) < 1e-6 && abs(stop.lng - place.lng) < 1e-6) }
    }

    @Test func showsExtrasInTheToursLanguage() throws {
        func tour(_ own: String, _ others: [String]) throws -> Tour {
            let translations = others.map { #"{"language":"\#($0)","title":"\#($0)","stops":[]}"# }.joined(separator: ",")
            return try JSONDecoder.api.decode(Tour.self, from: Data(#"{"id":"t","title":"own","summary":"","place":"","author":null,"revision":1,"updated_at":1,"is_owner":false,"anyone_can_edit":true,"share_url":"https://x.test/t/t","cover_media_id":null,"media":[],"stops":[],"language":"\#(own)","translations":[\#(translations)]}"#.utf8))
        }
        let extras = try tour("en", ["es", "fr"])
        #expect(extras.language(matching: "es", or: "fr") == "es")
        #expect(extras.language(matching: "en", or: "fr") == nil) // its own, not the phone's
        #expect(extras.language(matching: "de", or: "fr") == "fr")
        #expect(extras.language(matching: nil, or: "fr") == "fr")
    }

    @Test func offersExtrasOnlyWhenThereAreSome() throws {
        func stop(_ detail: String) throws -> Stop {
            try JSONDecoder.api.decode(Stop.self, from: Data(#"{"id":"s","title":"","text":"","directions":"","lat":0,"lng":0,"media":[],"detail_tour":\#(detail)}"#.utf8))
        }
        #expect(try stop("null").extras == nil)
        #expect(try stop(#"{"id":"d","title":"","stop_count":0,"cover_media_id":null}"#).extras == nil)
        #expect(try stop(#"{"id":"d","title":"","stop_count":3,"cover_media_id":null}"#).extras?.id == "d")
    }

    @Test func framesAnyWalk() throws {
        func map(_ places: [(Double, Double)]) throws -> PosterMap {
            let stops = places.enumerated().map { "{\"id\":\"\($0)\",\"title\":\"\",\"text\":\"\",\"directions\":\"\",\"lat\":\($1.0),\"lng\":\($1.1),\"media\":[]}" }.joined(separator: ",")
            let decoded = try JSONDecoder.api.decode([Stop].self, from: Data("[\(stops)]".utf8))
            let frame = try #require(PosterMap.Frame(decoded))
            #expect(!frame.tiles.isEmpty && frame.tiles.count <= 16)
            return PosterMap(stops: decoded, frame: frame) { _ in nil }
        }
        // One spot, a short walk, a long thin one, a road trip.
        for places in [[(51.5, -0.1)], [(51.5, -0.1), (51.503, -0.11)], [(41.89, 12.48), (41.89, 12.6)], [(64.1, -21.9), (63.4, -19.0), (64.0, -16.2)]] {
            let map = try map(places)
            #expect(map.legs.count == places.count - 1)
            for size in [CGSize(width: 322, height: 430), CGSize(width: 38, height: 46), CGSize(width: 118, height: 108), CGSize(width: 700, height: 440), CGSize(width: 250, height: 520)] {
                let crop = map.crop(for: size)
                #expect(abs(crop.width / crop.height - size.width / size.height) < 0.01)
                #expect(PosterMap.bounds.insetBy(dx: -0.01, dy: -0.01).contains(crop))
                #expect(map.stops.allSatisfy(crop.contains), "\(places) in \(size)")
            }
        }
    }

    @Test func dotsRunEvenlyBetweenStops() {
        let ends = [CGPoint(x: 16, y: 0), CGPoint(x: 16, y: 96)], dots = WalkDots.along(ends, clearOf: [(ends[0], 23), (ends[1], 23)], every: 9)
        let gaps = zip(dots, dots.dropFirst()).map { $1.y - $0.y }
        #expect(dots.first!.y >= 23 && dots.last!.y <= 73)
        #expect(gaps.allSatisfy { abs($0 - 9) <= 2 } && gaps.max()! - gaps.min()! <= 1.01)
        #expect(WalkDots.along(ends, clearOf: [(ends[0], 50), (ends[1], 50)], every: 9).isEmpty) // numbers that touch
    }

    @Test @MainActor func photosKeepClearOfTheWalk() throws {
        // A walk down the side, one across the top, a loop, a single place.
        let walks: [[CGPoint]] = [[CGPoint(x: 0.2, y: 0.1), CGPoint(x: 0.25, y: 0.5), CGPoint(x: 0.2, y: 0.9)], [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.9, y: 0.25)],
                                  [CGPoint(x: 0.2, y: 0.15), CGPoint(x: 0.8, y: 0.15), CGPoint(x: 0.5, y: 0.4)], [CGPoint(x: 0.5, y: 0.5)]]
        for (size, detail) in [(CGSize(width: 322, height: 402), TicketArt.Detail.full), (CGSize(width: 302, height: 328), .full), (CGSize(width: 181, height: 162), .small)] {
            for walk in walks {
                let stops = walk.map { (CGPoint(x: $0.x * size.width, y: $0.y * size.height), detail == .full ? 17.0 : 8.5) }
                for tear in [Edge.bottom, .trailing] {
                    let spot = try #require(PhotoSpot.find(around: ([], stops), from: 0, size: size, tear: tear, detail: detail)?.0)
                    let outside = spot.radius + PhotoSpot.ring(detail)
                    #expect(spot.radius >= (detail == .full ? 50 : 26))
                    for (p, reach) in stops { #expect(hypot(p.x - spot.center.x, p.y - spot.center.y) >= outside + reach, "\(walk) in \(size)") }
                    let toTear = tear == .bottom ? size.height - spot.center.y : size.width - spot.center.x
                    #expect(toTear - outside >= 10, "The photo shouldn't touch the dots")
                    #expect(CGRect(origin: .zero, size: size).contains(CGRect(x: spot.center.x - outside, y: spot.center.y - outside, width: outside * 2, height: outside * 2)))
                }
            }
        }
    }

    @Test func ticketsAreReadable() throws {
        func contrast(_ a: RGB, _ b: RGB) -> Double { (max(a.luminance, b.luminance) + 0.05) / (min(a.luminance, b.luminance) + 0.05) }
        for color in TicketColor.all + [.plain] { #expect(contrast(color.paper, color.ink) >= 4.2, "\(color.paper)") }
        // The walk is never white.
        for color in TicketColor.all { #expect(contrast(color.paper, color.line) >= 3.5 && color.line != .white, "\(color.paper)") }
    }

    @Test func findsTheCityATourIsIn() {
        func city(_ latitude: Double, _ longitude: Double) -> String? { City.at(CLLocation(latitude: latitude, longitude: longitude))?.id }
        #expect(city(37.1773, -3.5986) == "granada")
        #expect(city(36.7213, -4.4214) == "malaga")
        #expect(city(36.7423, -5.1671) == "ronda")
        #expect(city(40.6892, -74.0445) == "new-york") // the Statue of Liberty
        #expect(city(52.2053, 0.1218) == nil) // Cambridge has no drawing of its own yet
        for city in City.all { #expect(city.ticket != .plain, "\(city.id)") }
        for city in City.all {
            #expect(UIImage(named: city.picture(wide: false)) != nil && UIImage(named: city.picture(wide: true)) != nil, "\(city.id)")
        }
    }

    @Test func fitsTicketsToTheScreen() {
        // Standing on a phone, lying down where it's wide and short, and always inside the room there is.
        for (room, lies) in [(CGSize(width: 402, height: 700), false), (CGSize(width: 375, height: 540), false), (CGSize(width: 1000, height: 1200), false),
                             (CGSize(width: 900, height: 560), true), (CGSize(width: 700, height: 430), true)] {
            let size = TicketRow.ticketSize(in: room, isAlone: false)
            #expect((size.width > size.height) == lies, "\(room)")
            #expect(size.width <= room.width - 80 && size.height <= room.height - 134, "\(room)")
        }
    }

    @Test func givesEachTourItsOwnColors() {
        // Muted colours that agents chose for real, mostly reds and browns.
        let muted = ["#8f303c", "#a85a32", "#376b74", "#2b4c74", "#a44035", "#982b2d", "#b82a34", "#945036", "#6f3f2f"].map(RGB.init(hex:))
        let pairs = TicketColor.choose(for: muted, used: [])
        #expect(Set(pairs).count == muted.count)
        #expect(TicketColor.all[pairs[1]].paper == RGB(hex: "#f08a24")) // rust is orange
        #expect(TicketColor.all[pairs[3]].paper == RGB(hex: "#1c3f94")) // navy is cobalt
        // One of the app's own is kept, even when it's taken.
        #expect(TicketColor.choose(for: [RGB(hex: "#ffd23d"), nil], used: [2]) == [2, 0])
        // Thirteen tours have to share one, and only one.
        #expect(Set(TicketColor.choose(for: Array(repeating: nil, count: 13), used: [])).count == 12)
        #expect(TicketColor.choose(for: [RGB(hex: "#000000"), RGB(hex: "#808080"), RGB(hex: "#ffffff")], used: []).count == 3)
    }
}
