import Foundation
import Network
import SwiftUI

/// The library, downloads and account. Everything needed offline lives in one folder per tour.
@Observable
final class Store {
    private(set) var library: [Listing] = [] { didSet { giveColors() } }
    private(set) var tours: [String: Tour] = [:]
    /// Downloaded tours and the revision on this phone.
    private(set) var downloaded: [String: Int] = [:]
    /// Downloads under way, and how far along each is.
    private(set) var downloads: [String: Double] = [:]
    /// Newest revision seen on the server, for offering updates.
    private(set) var latest: [String: Int] = [:]
    /// Tours whose narration is being recorded on this phone, and how many stops are done.
    private(set) var narrating: [String: (done: Int, total: Int)] = [:]
    /// The language chosen for each tour, empty for its own. Remembered between launches.
    private var chosenLanguages = UserDefaults.standard.dictionary(forKey: "languages") as? [String: String] ?? [:]

    /// The language to show a tour in: the visitor's choice, or else the one that fits their phone. Nil for its own.
    func language(for tour: Tour) -> String? {
        guard let chosen = chosenLanguages[tour.id], tour.languages.contains(chosen.isEmpty ? nil : chosen) else { return tour.preferredLanguage() }
        return chosen.isEmpty ? nil : chosen
    }

    func choose(_ language: String?, for id: String) {
        chosenLanguages[id] = language ?? ""
        UserDefaults.standard.set(chosenLanguages, forKey: "languages")
    }
    private let narrator = Narrator()
    private(set) var user: User?
    private(set) var isOnline = true
    /// Online, and not in Low Data Mode.
    private var mayDownload = false
    /// On cellular, or a phone's hotspot.
    private var onCellular = false
    /// Whether tours download over cellular as well as Wi-Fi. Remembered between launches.
    var cellularDownloads = UserDefaults.standard.object(forKey: "cellularDownloads") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(cellularDownloads, forKey: "cellularDownloads")
            if cellularDownloads { Task { await sync() } }
        }
    }
    var canDownload: Bool { mayDownload && (cellularDownloads || !onCellular) }
    /// How many stop screens are open. Updates wait, so a tour never changes while it's being followed.
    private(set) var touring = 0
    private var isUpdating = false
    /// Asked to sync while one was running, so one more round is due.
    private var syncAgain = false
    private var lastCheck = Date.distantPast
    /// The pages open over the library: tours by id, and `AllTours.path` and `CityPage.door`.
    var path: [String] = []
    /// The library has had its first refresh, so the launch animation can finish.
    var isLoaded = false

    private(set) var api = API()
    /// Tours bought on this Apple ID: the App Store's signed record of each purchase, by product.
    var owned: [String: String] = UserDefaults.standard.dictionary(forKey: "owned") as? [String: String] ?? [:] {
        didSet {
            UserDefaults.standard.set(owned, forKey: "owned")
            api.purchases = Array(owned.values)
        }
    }
    private let root: URL
    private let monitor = NWPathMonitor()
    var isSignedIn: Bool { api.token != nil }

    init(root: URL = .applicationSupportDirectory.appending(path: "Tours"), token: String? = Keychain.token) {
        self.root = root
        api.token = token
        api.purchases = Array(owned.values)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Everything here can be downloaded again, so keep it out of iCloud backups.
        var folder = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)

        library = read([Listing].self, root.appending(path: "library.json")) ?? []
        user = UserDefaults.standard.data(forKey: "user").flatMap { try? JSONDecoder().decode(User.self, from: $0) }
        for listing in library {
            restore(listing.id)
        }
        // Tours inside those, which the library doesn't list.
        for listing in library { for id in inside(listing.id) { restore(id) } }
        giveColors()
        #if DEBUG
        if ProcessInfo.processInfo.environment["TG_OFFLINE"] != nil { isOnline = false; return }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            MainActor.assumeIsolated { // delivered on the main queue below
                guard let self else { return }
                self.isOnline = online
                let could = self.canDownload
                self.mayDownload = online && !path.isConstrained
                self.onCellular = path.isExpensive
                if self.canDownload && !could { Task { await self.sync() } }
            }
        }
        monitor.start(queue: .main)
    }

    /// Reads a tour from disk, then any that its stops open.
    private func restore(_ id: String) {
        guard tours[id] == nil, let tour = read(Tour.self, folderURL(id).appending(path: "tour.json")) else { return }
        tours[id] = tour
        if let revision = read(Int.self, folderURL(id).appending(path: "downloaded.json")) { downloaded[id] = revision }
        tour.detailIDs.forEach(restore)
    }

    /// Every tour reachable through a tour's stops that is on this phone, not counting itself.
    private func inside(_ id: String) -> Set<String> {
        var found: Set<String> = [], queue = [id]
        while let next = queue.popLast() {
            for detail in tours[next]?.detailIDs ?? [] where detail != id && tours[detail] != nil && found.insert(detail).inserted { queue.append(detail) }
        }
        return found
    }

    // MARK: Files

    func folderURL(_ id: String) -> URL { root.appending(path: id) }

    private func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder.api.decode(type, from: $0) }
    }

    private func write<T: Encodable>(_ value: T, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.api.encode(value).write(to: url, options: .atomic)
    }

    private func saveLibrary() { try? write(library, root.appending(path: "library.json")) }

    /// The file on this phone if there is one, otherwise its web address.
    func url(for media: Media, in tourID: String) -> URL {
        let local = folderURL(tourID).appending(path: media.fileName)
        return FileManager.default.fileExists(atPath: local.path) ? local : media.url
    }

    func coverURL(for listing: Listing) -> URL? {
        guard let id = listing.coverMediaId else { return nil }
        if let cover = tours[listing.id]?.allMedia.first(where: { $0.id == id }) { return url(for: cover, in: listing.id) }
        return API.origin.appending(path: "media/\(id)")
    }

    func coverURL(for detail: DetailTour) -> URL? {
        guard let id = detail.coverMediaId else { return nil }
        if let cover = tours[detail.id]?.allMedia.first(where: { $0.id == id }) { return url(for: cover, in: detail.id) }
        return API.origin.appending(path: "media/\(id)")
    }

    struct Preview { let title: String, cover: URL? }

    /// What's known about a tour before it's been fetched, from wherever it was opened.
    func preview(of id: String) -> Preview? {
        if let listing = library.first(where: { $0.id == id }) { return Preview(title: listing.title, cover: coverURL(for: listing)) }
        let detail = tours.values.lazy.flatMap(\.stops).compactMap(\.detailTour).first { $0.id == id }
        return detail.map { Preview(title: $0.title, cover: coverURL(for: $0)) }
    }

    func basemap(_ id: String) async -> Basemap? {
        guard let tour = tours[id] else { return nil }
        let folder = folderURL(id)
        return await Task.detached { Basemap(tiles: Basemap.tiles(for: tour.stops), in: folder) }.value
    }

    func hasBasemap(_ id: String) -> Bool {
        guard let tour = tours[id] else { return false }
        return Basemap.tiles(for: tour.stops).allSatisfy { FileManager.default.fileExists(atPath: folderURL(id).appending(path: $0.fileName).path) }
    }

    // MARK: Listening

    /// The stop last open in a tour, and when, for carrying on from it.
    nonisolated struct LeftOff: Codable, Sendable { let stop: String; let at: Date }
    private(set) var leftOff: [String: LeftOff] = UserDefaults.standard.data(forKey: "leftOff").flatMap { try? JSONDecoder().decode([String: LeftOff].self, from: $0) } ?? [:]

    func heard(_ stop: String, in tour: String) {
        leftOff[tour] = LeftOff(stop: stop, at: .now)
        UserDefaults.standard.set(try? JSONEncoder().encode(leftOff), forKey: "leftOff")
    }

    // MARK: Library

    /// Once a tour is here, as its maker's colour comes with it.
    private func giveColors() {
        TicketColor.give(to: library.compactMap { tours[$0.id] }.map { ($0.id, $0.accentColor) })
    }

    /// The library without tours that are already inside another one here.
    var shelf: [Listing] {
        let ids = Set(library.map(\.id))
        return library.filter { listing in !(listing.partOf ?? []).contains { ids.contains($0) } }
    }

    func refresh() async throws {
        guard isSignedIn else { return }
        let remote: [Listing]
        do { remote = try await api.tours() } catch let error as APIError where error.status == 401 {
            clearSession()
            throw error
        }
        for listing in remote { latest[listing.id] = listing.revision }
        // A downloaded tour stays, even if its author has since deleted it.
        let ids = Set(remote.map(\.id))
        library = remote + library.filter { !ids.contains($0.id) && downloaded[$0.id] != nil }
        saveLibrary()
        Task { await sync() }
    }

    /// Opens a tour, fetching the newest version unless a downloaded copy is in use.
    /// One opened from another tour's stop isn't added to the library.
    func load(_ id: String, fromStop: Bool = false) async throws {
        do {
            let tour = try await api.tour(id)
            try adopt(tour)
            if !fromStop, !library.contains(where: { $0.id == id }) {
                library.insert(tour.listing, at: 0)
                saveLibrary()
                if isSignedIn, !tour.isOwner { try? await api.save(id) }
            }
            Task { await sync() }
        } catch {
            if tours[id] == nil { throw error }
        }
    }

    /// Takes the server's version, except that a downloaded tour keeps its content until it's updated.
    private func adopt(_ tour: Tour) throws {
        latest[tour.id] = tour.revision
        guard let revision = downloaded[tour.id], revision != tour.revision, var saved = tours[tour.id] else { return try keep(tour) }
        saved.isOwner = tour.isOwner
        saved.anyoneCanEdit = tour.anyoneCanEdit
        try keep(saved)
    }

    /// Takes the server's copy of a tour even when a downloaded one is in use, as after it's bought.
    func replace(_ tour: Tour) throws { try keep(tour) }

    private func keep(_ tour: Tour) throws {
        try write(tour, folderURL(tour.id).appending(path: "tour.json"))
        tours[tour.id] = tour
        giveColors()
        if let i = library.firstIndex(where: { $0.id == tour.id }) {
            var listing = tour.listing
            listing.partOf = library[i].partOf
            library[i] = listing
            saveLibrary()
        }
    }

    func open(_ url: URL) -> Bool {
        if let code = claimCode(from: url) { claiming = code; return true }
        guard let link = tourLink(from: url) else { return false }
        path = [link.tour]
        openingStop = link.stop.map { (link.tour, $0) }
        return true
    }

    /// An invitation to accept a tour made for the user's place, waiting for them to say yes.
    var claiming: String?

    /// Accepts an invitation: the tour becomes the user's to edit, and opens.
    func accept(_ code: String, tour: String) async throws {
        try await api.accept(code)
        claiming = nil
        try? await refresh()
        path = [tour]
    }

    /// A stop a link asked for, opened once its tour has loaded.
    var openingStop: (tour: String, stop: String)?

    /// Deletes a tour you own for everyone, or takes someone else's out of your library.
    func remove(_ listing: Listing) async throws {
        if listing.isOwner { try await api.deleteTour(listing.id) } else if isSignedIn { try await api.unsave(listing.id) }
        library.removeAll { $0.id == listing.id }
        saveLibrary()
        let held = inside(listing.id)
        forget(listing.id)
        for id in held.subtracting(kept) { forget(id) }
    }

    func setAnyoneCanEdit(_ id: String, _ on: Bool) async throws {
        let before = latest[id]
        let tour = try await api.setAnyoneCanEdit(id, on)
        // Changing this needs no new download, so a copy that was up to date stays that way.
        if let have = downloaded[id], have == before, tour.revision == have + 1 {
            try write(tour.revision, folderURL(id).appending(path: "downloaded.json"))
            downloaded[id] = tour.revision
        }
        try adopt(tour)
    }

    /// Tours in the library, and those inside them.
    private var kept: Set<String> { library.reduce(into: Set(library.map(\.id))) { $0.formUnion(inside($1.id)) } }

    private func forget(_ id: String) {
        try? FileManager.default.removeItem(at: folderURL(id))
        tours[id] = nil; downloaded[id] = nil; downloads[id] = nil; latest[id] = nil
    }

    // MARK: Downloads

    /// Whether the phone's copy is missing or out of date.
    func needsDownload(_ id: String) -> Bool { downloaded[id] == nil || updateAvailable(id) }

    func updateAvailable(_ id: String) -> Bool {
        guard let have = downloaded[id], let newest = latest[id] else { return false }
        return newest > have || !hasToursInside(id)
    }

    /// Whether every tour inside a downloaded one is on this phone as well. Versions of the app from before
    /// tours could hold others saved only the outer one.
    func hasToursInside(_ id: String) -> Bool {
        var seen: Set<String> = [id], queue = tours[id]?.detailIDs ?? []
        while let next = queue.popLast() {
            guard seen.insert(next).inserted else { continue }
            guard downloaded[next] != nil else { return false }
            queue += tours[next]?.detailIDs ?? []
        }
        return true
    }

    func startTouring() { touring += 1 }

    func stopTouring() {
        touring = max(0, touring - 1)
        if touring == 0 { Task { await sync() } }
    }

    /// Saves every tour in the library to the phone, and keeps them up to date.
    func sync() async {
        guard canDownload else { return }
        guard !isUpdating else { syncAgain = true; return }
        isUpdating = true
        defer { isUpdating = false }
        repeat { syncAgain = false; await syncOnce() } while syncAgain
    }

    private func syncOnce() async {
        if lastCheck.timeIntervalSinceNow < -600 {
            lastCheck = .now
            // The library only lists new versions for someone signed in, so ask about each download.
            for id in downloaded.keys { if let tour = try? await api.tour(id) { try? adopt(tour) } }
        }
        await updateDownloads()
    }

    /// Tours in the library first, as each brings the ones inside it. Updates wait until no tour is being followed.
    func updateDownloads() async {
        let shown = library.map(\.id)
        for id in shown + downloaded.keys.filter({ !shown.contains($0) }) where needsDownload(id) && (downloaded[id] == nil || touring == 0) {
            await download(id)
        }
    }

    /// Fetches a tour and everything in it. If that fails, the tour is read from the network until the next try.
    func download(_ id: String) async {
        guard downloads[id] == nil else { return }
        let isUpdate = downloaded[id] != nil
        downloads[id] = 0
        var inner: [String] = []
        defer { for id in inner { downloads[id] = nil } }
        // Lets a download finish if the phone is locked partway through.
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }
        do {
            // The tour, and every tour its stops open.
            var found = [try await api.tour(id)]
            var queue = found[0].detailIDs
            while let next = queue.popLast() {
                guard !found.contains(where: { $0.id == next }) else { continue }
                do {
                    let tour = try await api.tour(next)
                    found.append(tour)
                    queue += tour.detailIDs
                } catch let error as APIError where error.status == 404 {} // deleted a moment ago
            }
            inner = found.dropFirst().map(\.id)
            for id in inner { downloads[id] = 0 }
            for tour in found { try FileManager.default.createDirectory(at: folderURL(tour.id), withIntermediateDirectories: true) }
            let missing = found.flatMap { tour in tour.allMedia.map { (media: $0, file: folderURL(tour.id).appending(path: $0.fileName)) } }
                .filter { !FileManager.default.fileExists(atPath: $0.file.path) }
            let total = Double(max(1, missing.reduce(0) { $0 + $1.media.size }))
            var done = 0.0
            try await withThrowingTaskGroup(of: Int.self) { group in
                var queue = missing.makeIterator()
                func next() {
                    guard let item = queue.next() else { return }
                    group.addTask { try await Self.fetch(item.media, to: item.file) }
                }
                for _ in 0..<4 { next() }
                while let size = try await group.next() {
                    done += Double(size)
                    for id in [id] + inner { downloads[id] = min(0.95, done / total * 0.95) }
                    next()
                }
            }
            for tour in found { try await Basemap.download(Basemap.tiles(for: tour.stops), to: folderURL(tour.id)) }
            if isUpdate && touring > 0 || !kept.contains(id) { throw CancellationError() } // a tour begun, or this one removed, meanwhile
            let before = inside(id)
            for tour in found.reversed() { // the outer tour last, so it's only marked as downloaded with all of it here
                let folder = folderURL(tour.id)
                try keep(tour)
                try write(tour.revision, folder.appending(path: "downloaded.json"))
                downloaded[tour.id] = tour.revision
                latest[tour.id] = tour.revision
                // Files from an older version of the tour.
                let wanted = Set(tour.allMedia.map(\.fileName) + Basemap.tiles(for: tour.stops).map(\.fileName) + tour.stops.map(Narrator.fileName) + ["tour.json", "downloaded.json"])
                for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !wanted.contains(file) {
                    try? FileManager.default.removeItem(at: folder.appending(path: file))
                }
            }
            for old in before.subtracting(kept) { forget(old) }
            downloads[id] = nil
            let ids = found.map(\.id)
            Task { for id in ids { await narrate(id) } }
        } catch {
            downloads[id] = nil
        }
    }

    nonisolated private static func fetch(_ media: Media, to destination: URL) async throws -> Int {
        let (temporary, response) = try await URLSession.shared.download(from: media.url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return media.size
    }

    /// A stop read aloud by the app. Downloaded tours keep their recordings; others go in the cache.
    func narration(for stop: Stop, in id: String) async throws -> URL {
        let saved = folderURL(id).appending(path: Narrator.fileName(for: stop))
        if FileManager.default.fileExists(atPath: saved.path) { return saved }
        return try await narrator.recording(for: stop, in: downloaded[id] == nil ? .cachesDirectory.appending(path: "Narration") : folderURL(id))
    }

    /// Records every stop of a downloaded tour that has no voice note, so playback starts at once later.
    func narrate(_ id: String) async {
        guard narrating[id] == nil, downloaded[id] != nil, let tour = tours[id] else { return }
        let folder = folderURL(id)
        let waiting = tour.stops.filter { Narrator.canRead($0) && !FileManager.default.fileExists(atPath: folder.appending(path: Narrator.fileName(for: $0)).path) }
        guard !waiting.isEmpty else { return }
        defer { narrating[id] = nil }
        for (i, stop) in waiting.enumerated() {
            narrating[id] = (i, waiting.count)
            guard downloaded[id] != nil, (try? await narration(for: stop, in: id)) != nil else { return }
        }
    }

    // MARK: Account

    func signIn(identityToken: String, nonce: String, name: String?) async throws {
        let session = try await api.signIn(identityToken: identityToken, nonce: nonce, name: name)
        Keychain.token = session.token
        api.token = session.token
        user = session.user
        UserDefaults.standard.set(try? JSONEncoder().encode(session.user), forKey: "user")
        // Bring along tours that were opened before signing in.
        for listing in library { try? await api.save(listing.id) }
        try? await refresh()
    }

    private func clearSession() {
        Keychain.token = nil
        api.token = nil
        user = nil
        UserDefaults.standard.removeObject(forKey: "user")
        library = library.filter { downloaded[$0.id] != nil }.map { var l = $0; l.isOwner = false; return l }
        saveLibrary()
    }

    func signOut() async {
        try? await api.signOut()
        clearSession()
    }

    func deleteAccount() async throws {
        try await api.deleteAccount()
        for id in kept { forget(id) }
        library = []
        clearSession()
    }
}
