import AVFoundation
import Testing
@testable import TourGuide

struct TourGuideTests {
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
