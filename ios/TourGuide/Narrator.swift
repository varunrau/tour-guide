import AVFoundation
import FluidAudio
import NaturalLanguage

/// Reads a stop aloud in the app's own guide voice, for stops without a voice note. The voice runs on
/// the phone's Neural Engine from a model inside the app, so it works offline. It only speaks English.
@Observable
final class Narrator {
    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { String(localized: "The guide’s voice isn’t available.") }
    }

    /// Change this whenever the voice or model changes, so old recordings aren't reused.
    private static let version = "1"
    private let engine = Engine()
    private var running: [String: Task<URL, Error>] = [:]

    static func canRead(_ stop: Stop) -> Bool {
        guard stop.voiceNotes.isEmpty, !stop.text.isEmpty else { return false }
        return NLLanguageRecognizer.dominantLanguage(for: stop.text.spoken) == .english
    }

    static func fileName(for stop: Stop) -> String { "narration-\(sha256(version + stop.text).prefix(24)).m4a" }

    /// The recording for a stop, made now if it doesn't exist. Asking again while it's being made waits for the same one.
    func recording(for stop: Stop, in folder: URL) async throws -> URL {
        let url = folder.appending(path: Self.fileName(for: stop))
        if FileManager.default.fileExists(atPath: url.path) { return url }
        if let task = running[url.path] { return try await task.value }
        let paragraphs = stop.text.components(separatedBy: "\n\n").map { $0.spoken.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let task = Task { () throws -> URL in
            try await engine.record(paragraphs, to: url)
            return url
        }
        running[url.path] = task
        defer { running[url.path] = nil }
        return try await task.value
    }

    /// Loads the model once and makes one recording at a time.
    private actor Engine {
        private var loaded: (PocketTtsManager, PocketTtsVoiceData)?
        private var last: Task<Void, Error>?

        func record(_ paragraphs: [String], to url: URL) async throws {
            let previous = last
            let task = Task {
                _ = try? await previous?.value
                try await make(paragraphs, url)
            }
            last = task
            try await task.value
        }

        private func make(_ paragraphs: [String], _ url: URL) async throws {
            let (manager, voice) = try await load()
            var samples: [Int16] = []
            for (i, paragraph) in paragraphs.enumerated() {
                if i > 0 { samples += [Int16](repeating: 0, count: 12_000) } // half a second
                let wav = try await manager.synthesize(text: paragraph, voiceData: voice)
                wav.dropFirst(44).withUnsafeBytes { raw in
                    samples += (0..<raw.count / 2).map { Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
                }
            }
            guard !samples.isEmpty else { throw Failure.unavailable }
            try Self.encode(samples, to: url)
        }

        private func load() async throws -> (PocketTtsManager, PocketTtsVoiceData) {
            if let loaded { return loaded }
            guard let folder = Bundle.main.url(forResource: "NarratorModel", withExtension: nil) else { throw Failure.unavailable }
            // Runs on the Neural Engine: iOS stops apps from using the GPU once the screen is locked.
            let manager = PocketTtsManager(language: .english, directory: folder, placement: .aneState)
            try await manager.initialize()
            let voice = try manager.loadClonedVoice(from: folder.appending(path: "voice.bin"))
            loaded = (manager, voice)
            return (manager, voice)
        }

        private static func encode(_ samples: [Int16], to url: URL) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let partial = url.deletingLastPathComponent().appending(path: "\(UUID().uuidString).m4a")
            do {
                let file = try AVAudioFile(forWriting: partial, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000,
                ])
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)),
                      let channel = buffer.floatChannelData?[0] else { throw Failure.unavailable }
                buffer.frameLength = AVAudioFrameCount(samples.count)
                for (i, s) in samples.enumerated() { channel[i] = Float(s) / 32_768 }
                try file.write(from: buffer)
            } catch {
                try? FileManager.default.removeItem(at: partial)
                throw error
            }
            // The file above is finished when it goes out of scope; only then give it its real name.
            try FileManager.default.moveItem(at: partial, to: url)
        }
    }
}
