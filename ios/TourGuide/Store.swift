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
    private let narrator = Narrator()
    private(set) var user: User?
    private(set) var isOnline = true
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
            if let tour = read(Tour.self, folderURL(listing.id).appending(path: "tour.json")) { tours[listing.id] = tour }
            if let revision = read(Int.self, folderURL(listing.id).appending(path: "downloaded.json")) { downloaded[listing.id] = revision }
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["TG_OFFLINE"] != nil { isOnline = false; return }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            MainActor.assumeIsolated { self?.isOnline = online } // delivered on the main queue below
        }
        monitor.start(queue: .main)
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
    }

    /// Opens a tour, fetching the newest version unless a downloaded copy is in use.
    func load(_ id: String) async throws {
        do {
            let tour = try await api.tour(id)
            try adopt(tour)
            if !library.contains(where: { $0.id == id }) {
                library.insert(tour.listing, at: 0)
                saveLibrary()
                if isSignedIn, !tour.isOwner { try? await api.save(id) }
            }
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
        if let i = library.firstIndex(where: { $0.id == tour.id }) { library[i] = tour.listing; saveLibrary() }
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
        forget(listing.id)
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

    private func forget(_ id: String) {
        try? FileManager.default.removeItem(at: folderURL(id))
        tours[id] = nil; downloaded[id] = nil; downloads[id] = nil; latest[id] = nil
    }

    // MARK: Downloads

    func updateAvailable(_ id: String) -> Bool {
        guard let have = downloaded[id], let newest = latest[id] else { return false }
        return newest > have
    }

    func download(_ id: String) async {
        if case .downloading = downloads[id] { return }
        downloads[id] = .downloading(0)
        // Lets a download finish if the phone is locked partway through.
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }
        do {
            let tour = try await api.tour(id)
            let folder = folderURL(id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let missing = tour.allMedia.filter { !FileManager.default.fileExists(atPath: folder.appending(path: $0.fileName).path) }
            let total = Double(max(1, missing.reduce(0) { $0 + $1.size }))
            var done = 0.0
            try await withThrowingTaskGroup(of: Int.self) { group in
                var queue = missing.makeIterator()
                func next() {
                    guard let media = queue.next() else { return }
                    group.addTask { try await Self.fetch(media, to: folder.appending(path: media.fileName)) }
                }
                for _ in 0..<4 { next() }
                while let size = try await group.next() {
                    done += Double(size)
                    downloads[id] = .downloading(min(0.95, done / total * 0.95))
                    next()
                }
            }
            let tiles = Basemap.tiles(for: tour.stops)
            try await Basemap.download(tiles, to: folder)
            try keep(tour)
            try write(tour.revision, folder.appending(path: "downloaded.json"))
            downloaded[id] = tour.revision
            latest[id] = tour.revision
            downloads[id] = nil
            Task { await narrate(id) }
            // Files from an older version of the tour.
            let wanted = Set(tour.allMedia.map(\.fileName) + tiles.map(\.fileName) + tour.stops.map(Narrator.fileName) + ["tour.json", "downloaded.json"])
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !wanted.contains(file) {
                try? FileManager.default.removeItem(at: folder.appending(path: file))
            }
        } catch {
            downloads[id] = .failed(error.localizedDescription)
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
        guard let tour = tours[id] else { return }
        try? FileManager.default.removeItem(at: folderURL(id))
        downloaded[id] = nil
        downloads[id] = nil
        try? keep(tour)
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
        for listing in library { forget(listing.id) }
        library = []
        clearSession()
    }
}
