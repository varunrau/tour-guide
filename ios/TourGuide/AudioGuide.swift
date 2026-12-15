import AVFoundation
import MediaPlayer
import SwiftUI

/// Plays a stop's voice notes, or reads its text aloud if it has none. Keeps going with the phone locked.
@Observable
final class AudioGuide {
    struct Track: Equatable { let title: String; let url: URL? ; let speech: String? }

    private(set) var stopID: String?
    private(set) var tracks: [Track] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isPreparing = false
    private(set) var elapsed = 0.0
    private(set) var duration = 0.0
    private(set) var failed = false
    /// Set by the stop screen so the lock screen's arrows can change stops.
    var onSkip: ((Int) -> Void)?

    private let player = AVPlayer()
    private var subtitle = ""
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
                  url: store.url(for: note, in: tour.id), speech: nil)
        }
        if tracks.isEmpty, !stop.text.isEmpty { tracks = [Track(title: stop.title, url: nil, speech: "\(stop.title). \(stop.text.spoken)")] }
    }

    func unload() {
        loading?.cancel()
        loading = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        stopID = nil; tracks = []; index = 0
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
                let url = if let url = track.url { url } else { try await Narrator.file(for: track.speech ?? "") }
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

/// Turns text into an audio file with the phone's own voice, so it can be paused, scrubbed and used offline.
enum Narrator {
    static func file(for text: String) async throws -> URL {
        let destination = URL.cachesDirectory.appending(path: "speech-\(sha256(text)).caf")
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        let partial = URL.cachesDirectory.appending(path: "\(UUID().uuidString).caf")
        let writer = SpeechWriter(url: partial)
        try await writer.write(text)
        try? FileManager.default.moveItem(at: partial, to: destination)
        return destination
    }
}

nonisolated private final class SpeechWriter: @unchecked Sendable {
    private let url: URL
    private let synthesizer = AVSpeechSynthesizer()
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var continuation: CheckedContinuation<Void, Error>?

    init(url: URL) { self.url = url }

    func write(_ text: String) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.withLock { continuation = c }
                let utterance = AVSpeechUtterance(string: text)
                utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
                synthesizer.write(utterance) { @Sendable [self] buffer in receive(buffer) }
            }
        } onCancel: { finish(.failure(CancellationError())) }
    }

    private func receive(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        // An empty buffer marks the end.
        guard pcm.frameLength > 0 else { return finish(.success(())) }
        do {
            try lock.withLock {
                guard continuation != nil else { return }
                if file == nil { file = try AVAudioFile(forWriting: url, settings: pcm.format.settings, commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved) }
                try file?.write(from: pcm)
            }
        } catch { finish(.failure(error)) }
    }

    private func finish(_ result: Result<Void, Error>) {
        let c = lock.withLock {
            let c = continuation
            continuation = nil
            let wroteNothing = file == nil
            file = nil // closes the file
            return c.map { ($0, wroteNothing) }
        }
        guard let (continuation, wroteNothing) = c else { return }
        if case .success = result, wroteNothing { continuation.resume(throwing: CocoaError(.fileWriteUnknown)) } else { continuation.resume(with: result) }
    }
}
