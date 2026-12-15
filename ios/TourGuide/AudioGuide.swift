import AVFoundation
import MediaPlayer
import SwiftUI

/// Plays a stop's voice notes, or has the narrator read its text if it has none. Keeps going with the phone locked.
@Observable
final class AudioGuide {
    struct Track: Equatable { let title: String; let url: URL?; let narration: Stop? }

    private(set) var stopID: String?
    private(set) var tracks: [Track] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isPreparing = false
    var isNarrated: Bool { tracks.indices.contains(index) && tracks[index].narration != nil }
    private(set) var elapsed = 0.0
    private(set) var duration = 0.0
    private(set) var failed = false
    /// Set by the stop screen so the lock screen's arrows can change stops.
    var onSkip: ((Int) -> Void)?

    private let player = AVPlayer()
    private var subtitle = ""
    private var record: ((Stop) async throws -> URL)?
    private var loading: Task<Void, Never>?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?

    init() {
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { if began { self?.pause() } }
        }
        setUpRemoteCommands()
    }

    func prepare(stop: Stop, tour: Tour, store: Store) {
        guard stopID != stop.id else { return }
        unload()
        stopID = stop.id
        subtitle = tour.title
        tracks = stop.voiceNotes.enumerated().map { i, note in
            Track(title: note.caption.isEmpty ? (stop.voiceNotes.count > 1 ? "\(stop.title), part \(i + 1)" : stop.title) : note.caption,
                  url: store.url(for: note, in: tour.id), narration: nil)
        }
        if Narrator.canRead(stop) {
            tracks = [Track(title: stop.title, url: nil, narration: stop)]
            record = { try await store.narration(for: $0, in: tour.id) }
            // Start now so it's likely ready by the time play is pressed, then get ahead by one stop.
            let next = tour.stops.firstIndex(of: stop).flatMap { tour.stops.dropFirst($0 + 1).first }
            Task {
                _ = try? await store.narration(for: stop, in: tour.id)
                if let next, stopID == stop.id, Narrator.canRead(next) { _ = try? await store.narration(for: next, in: tour.id) }
            }
        }
    }

    func unload() {
        loading?.cancel()
        loading = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        stopID = nil; tracks = []; index = 0; record = nil
        isPlaying = false; isPreparing = false; failed = false
        elapsed = 0; duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func toggle() { isPlaying || isPreparing ? pause() : play() }

    func play(track: Int) {
        guard tracks.indices.contains(track) else { return }
        loading?.cancel()
        isPreparing = false
        player.replaceCurrentItem(with: nil)
        index = track; elapsed = 0; duration = 0
        play()
    }

    func play() {
        guard tracks.indices.contains(index), !isPreparing else { return }
        failed = false
        if player.currentItem != nil { start(); return }
        let track = tracks[index]
        isPreparing = true
        loading = Task {
            do {
                let source: URL? = if let stop = track.narration { try await record?(stop) } else { track.url }
                guard let url = source else { throw Narrator.Failure.unavailable }
                let asset = AVURLAsset(url: url)
                let length = try await asset.load(.duration).seconds
                try Task.checkCancellation()
                duration = length.isFinite ? length : 0
                let item = AVPlayerItem(asset: asset)
                if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
                endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.finishedTrack() }
                }
                player.replaceCurrentItem(with: item)
                isPreparing = false
                start()
            } catch {
                guard !Task.isCancelled else { return }
                isPreparing = false
                failed = true
            }
        }
    }

    private func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        isPlaying = true
        publish()
    }

    func pause() {
        loading?.cancel()
        isPreparing = false
        player.pause()
        isPlaying = false
        publish()
    }

    func seek(to seconds: Double) {
        guard player.currentItem != nil else { return }
        elapsed = min(max(0, seconds), duration)
        player.seek(to: CMTime(seconds: elapsed, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        publish()
    }

    private func tick(_ seconds: Double) {
        guard player.currentItem != nil, seconds.isFinite else { return }
        elapsed = seconds
        // Playback can stop without us, such as when headphones are unplugged.
        if isPlaying, player.timeControlStatus == .paused, seconds < duration - 0.5 { isPlaying = false; publish() }
    }

    private func finishedTrack() {
        if index + 1 < tracks.count { play(track: index + 1); return }
        // Wait here rather than moving on: the visitor still has to walk to the next stop.
        isPlaying = false
        index = 0
        player.replaceCurrentItem(with: nil)
        elapsed = 0
        publish()
    }

    // MARK: Lock screen

    private func publish() {
        guard tracks.indices.contains(index) else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: tracks[index].title,
            MPMediaItemPropertyArtist: subtitle,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (AudioGuide, Double) -> Void) {
            weak let guide = self
            command.addTarget { @Sendable [weak guide] event in
                let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
                Task { @MainActor [weak guide] in if let guide { action(guide, position) } }
                return .success
            }
        }
        on(center.playCommand) { guide, _ in guide.play() }
        on(center.pauseCommand) { guide, _ in guide.pause() }
        on(center.togglePlayPauseCommand) { guide, _ in guide.toggle() }
        on(center.changePlaybackPositionCommand) { guide, position in guide.seek(to: position) }
        on(center.nextTrackCommand) { guide, _ in guide.onSkip?(1) }
        on(center.previousTrackCommand) { guide, _ in guide.onSkip?(-1) }
    }
}
