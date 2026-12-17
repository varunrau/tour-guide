import Foundation
import Network
import SwiftUI

/// The library, downloads and account. Everything needed offline lives in one folder per tour.
@Observable
final class Store {
    enum Download: Equatable { case downloading(Double), failed(String) }

    private(set) var library: [Listing] = []
    private(set) var tours: [String: Tour] = [:]
    /// Downloaded tours and the revision on this phone.
    private(set) var downloaded: [String: Int] = [:]
    private(set) var downloads: [String: Download] = [:]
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
    /// On Wi-Fi that isn't a phone's hotspot, and without Low Data Mode.
    private var onWiFi = false
    /// How many stop screens are open. Updates wait, so a tour never changes while it's being followed.
    private var touring = 0
    private var isUpdating = false
    private var lastCheck = Date.distantPast
    var path: [String] = []

    private(set) var api = API()
    private let root: URL
    private let monitor = NWPathMonitor()
    var isSignedIn: Bool { api.token != nil }

    init(root: URL = .applicationSupportDirectory.appending(path: "Tours"), token: String? = Keychain.token) {
        self.root = root
        api.token = token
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
        #if DEBUG
        if ProcessInfo.processInfo.environment["TG_OFFLINE"] != nil { isOnline = false; return }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let free = online && !path.isExpensive && !path.isConstrained && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
            MainActor.assumeIsolated { // delivered on the main queue below
                guard let self else { return }
                self.isOnline = online
                let joined = free && !self.onWiFi
                self.onWiFi = free
                if joined { Task { await self.updateOnWiFi() } }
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

    private func folderURL(_ id: String) -> URL { root.appending(path: id) }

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

    // MARK: Library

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
        Task { await updateOnWiFi() }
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
            if updateAvailable(id) { Task { await updateOnWiFi() } }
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

    private func keep(_ tour: Tour) throws {
        try write(tour, folderURL(tour.id).appending(path: "tour.json"))
        tours[tour.id] = tour
        if let i = library.firstIndex(where: { $0.id == tour.id }) {
            var listing = tour.listing
            listing.partOf = library[i].partOf
            library[i] = listing
            saveLibrary()
        }
    }

    func open(_ url: URL) -> Bool {
        guard let id = tourID(from: url) else { return false }
        path = [id]
        return true
    }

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

    /// Whether another download includes this tour, so it can't be removed by itself.
    func isPartOfDownload(_ id: String) -> Bool { downloaded.keys.contains { $0 != id && inside($0).contains(id) } }

    func startTouring() { touring += 1 }

    func stopTouring() {
        touring = max(0, touring - 1)
        if touring == 0 { Task { await updateOnWiFi() } }
    }

    /// Brings downloaded tours up to date when that costs the visitor nothing.
    func updateOnWiFi() async {
        guard onWiFi, touring == 0, !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        if lastCheck.timeIntervalSinceNow < -600 {
            lastCheck = .now
            // The library only lists new versions for someone signed in, so ask about each download.
            for id in downloaded.keys { if let tour = try? await api.tour(id) { try? adopt(tour) } }
        }
        await updateDownloads()
    }

    func updateDownloads() async {
        // Tours in the library first, as each brings the ones inside it.
        let shown = Set(library.map(\.id))
        for id in downloaded.keys.sorted(by: { shown.contains($0) && !shown.contains($1) }) where updateAvailable(id) && touring == 0 {
            await download(id, quietly: true)
        }
    }

    /// Fetches a tour and everything in it. Quietly means nobody asked: it gives way to a tour in progress and doesn't report failure.
    func download(_ id: String, quietly: Bool = false) async {
        if case .downloading = downloads[id] { return }
        let isUpdate = downloaded[id] != nil
        downloads[id] = .downloading(0)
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
            for id in inner { downloads[id] = .downloading(0) }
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
                    for id in [id] + inner { downloads[id] = .downloading(min(0.95, done / total * 0.95)) }
                    next()
                }
            }
            for tour in found { try await Basemap.download(Basemap.tiles(for: tour.stops), to: folderURL(tour.id)) }
            if quietly && touring > 0 || isUpdate && downloaded[id] == nil { throw CancellationError() } // begun, or removed, meanwhile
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
            downloads[id] = quietly || error is CancellationError ? nil : .failed(error.localizedDescription)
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

    func removeDownload(_ id: String) {
        guard !isPartOfDownload(id) else { return }
        // Tours inside this one go too, unless another download still needs them.
        let needed = library.filter { $0.id != id && downloaded[$0.id] != nil }.reduce(into: Set<String>()) { $0.formUnion(inside($1.id)) }
        for id in inside(id).subtracting(needed).union([id]) {
            guard let tour = tours[id] else { continue }
            try? FileManager.default.removeItem(at: folderURL(id))
            downloaded[id] = nil
            downloads[id] = nil
            try? keep(tour)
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
