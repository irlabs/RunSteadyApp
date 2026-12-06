import AVFoundation
import RunSteadyKit
import WatchKit

/// Haptic, chime and spoken cues. Other audio (the user's music or podcast) dips only while a cue
/// sounds (H7): each chime with its haptic (target reached and every reminder after it) and each
/// spoken kilometre. Right after, the audio session is deactivated so the music comes back up. A
/// deactivation can fail while the session is still busy; it is retried, and the session is never left
/// active once nothing plays or speaks. Every duck, restore and audio session error is logged.
@MainActor
final class Cues: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    /// F5, chosen in the voice lab on the Series 5: Daniel (en-GB), full volume. G1: back to the normal rate.
    static let voiceIdentifier = "com.apple.voice.compact.en-GB.Daniel"
    static let rate: Float = 0.5
    static let volume: Float = 1.0

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private lazy var chime = Self.makeChime()
    /// The target was reached and next isn't tapped yet: reminders keep coming.
    private var awaitingTap = false
    /// Between a haptic and its chime (G2's 0.3 s).
    private var chimePending = false
    /// Utterances queued or speaking (counted ourselves: `isSpeaking` lags in the delegate callbacks).
    private var utterances = 0
    /// Our audio session is active, so other audio is ducked.
    private var ducked = false
    private var restoreAttempt = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Daniel when this watch has him, otherwise the default British English voice.
    static var voice: AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice(identifier: voiceIdentifier) ?? AVSpeechSynthesisVoice(language: "en-GB")
    }

    func targetReached() {
        awaitingTap = true
        chimeAndTap()
    }

    /// F4: the same chime and haptic every few seconds until next is tapped; each one dips the music.
    func reminder() {
        guard awaitingTap else { return }
        chimeAndTap()
    }

    /// The user tapped next: no more reminders, and a chime still sounding stops.
    func acknowledged() {
        awaitingTap = false
        chimePending = false
        if player?.isPlaying == true { player?.stop() }
        player = nil
        restoreIfQuiet()
    }

    /// G2: the haptic first, the chime a moment later. On the Series 5 a haptic that started together
    /// with the chime was not felt (a guess at the cause; the diagnostics screen tests it on the device).
    static let chimeDelay: Duration = .milliseconds(300)

    /// - Parameter always: chime even if next was tapped in between (diagnostics).
    private func chimeAndTap(always: Bool = false) {
        WKInterfaceDevice.current().play(.notification)
        // Ducking takes a moment; start it with the haptic so the chime sounds over lowered music.
        duck("chime")
        chimePending = true
        Task {
            try? await Task.sleep(for: Self.chimeDelay)
            chimePending = false
            // Next tapped in between: no chime for a segment that's already over.
            guard always || awaitingTap else { return restoreIfQuiet() }
            playChime()
        }
    }

    private func playChime() {
        do {
            let player = try AVAudioPlayer(data: chime)
            player.delegate = self
            self.player = player
            if !player.play() {
                Diag.log("Audio", "Chime did not play")
                self.player = nil
                restoreIfQuiet()
            }
        } catch {
            Diag.log("Audio", "Chime failed: \(error.localizedDescription)")
            restoreIfQuiet()
        }
    }

    // MARK: G2 haptic check (diagnostics)

    enum HapticTest: String, CaseIterable, Identifiable {
        case hapticOnly = "Haptic only"
        case hapticDucked = "Haptic, audio ducked"
        case chimeOnly = "Chime only"
        case together = "Both at once (old)"
        case hapticThenChime = "Haptic, then chime (new)"
        var id: String { rawValue }
    }

    /// Plays one pattern; all but "Haptic only" go through the same ducking audio session as a run.
    func test(_ pattern: HapticTest) {
        Diag.log("Haptic", "Test: \(pattern.rawValue)")
        switch pattern {
        case .hapticOnly:
            WKInterfaceDevice.current().play(.notification)
        case .hapticDucked:
            duck("test")
            WKInterfaceDevice.current().play(.notification)
            Task {
                try? await Task.sleep(for: .seconds(1))
                restoreIfQuiet()
            }
        case .chimeOnly:
            duck("test")
            playChime()
        case .together:
            duck("test")
            WKInterfaceDevice.current().play(.notification)
            playChime()
        case .hapticThenChime:
            chimeAndTap(always: true)
        }
    }

    func announce(kilometre: Int, paceSecondsPerKm: Double?) {
        var text = "\(kilometre) kilometre\(kilometre == 1 ? "" : "s")."
        if let pace = paceSecondsPerKm, pace.isFinite, pace > 0 {
            let total = Int(pace.rounded())
            text += " Pace \(total / 60) minutes \(total % 60) per kilometre."
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice
        utterance.rate = Self.rate
        utterance.volume = Self.volume
        speak(utterance, reason: "km \(kilometre)")
    }

    /// Voice lab (diagnostics): speak `text` the way a run cue would, through the same ducking audio session.
    func preview(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Float, volume: Float) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice ?? AVSpeechSynthesisVoice(language: "en-GB")
        utterance.rate = rate
        utterance.volume = volume
        speak(utterance, reason: "voice lab")
    }

    private func speak(_ utterance: AVSpeechUtterance, reason: String) {
        duck(reason)
        utterances += 1
        synthesizer.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.utteranceEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.utteranceEnded() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if self.player === player { self.player = nil }
            self.restoreIfQuiet()
        }
    }

    private func utteranceEnded() {
        utterances = max(0, utterances - 1)
        restoreIfQuiet()
    }

    // MARK: Ducking (H7)

    private var isQuiet: Bool { utterances == 0 && !chimePending && player?.isPlaying != true }

    private func duck(_ reason: String) {
        restoreAttempt = 0
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
            try session.setActive(true)
            if !ducked { Diag.log("Audio", "Duck (\(reason))") }
            ducked = true
        } catch {
            Diag.log("Audio", "Duck (\(reason)) failed: \(error.localizedDescription)")
        }
    }

    /// Brings other audio back up once nothing of ours plays or speaks. Deactivating fails while the
    /// session is still busy (seen: music stayed down after next until the following km cue); then it
    /// tries again shortly, a few times.
    private func restoreIfQuiet() {
        guard ducked, isQuiet else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ducked = false
            Diag.log("Audio", "Restore\(restoreAttempt > 0 ? " (try \(restoreAttempt + 1))" : "")")
            restoreAttempt = 0
        } catch {
            restoreAttempt += 1
            Diag.log("Audio", "Restore failed (try \(restoreAttempt)): \(error.localizedDescription)")
            guard restoreAttempt < 6 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                restoreIfQuiet()
            }
        }
    }

    /// Two-note chime as an in-memory 16-bit mono WAV, so no audio asset is needed.
    private static func makeChime() -> Data {
        let sampleRate = 22_050.0
        var samples: [Int16] = []
        for (frequency, length) in [(880.0, 0.14), (1318.5, 0.26)] {
            let count = Int(sampleRate * length)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let envelope = min(1, Double(i) / 200) * pow(1 - Double(i) / Double(count), 1.5)
                samples.append(Int16(sin(2 * .pi * frequency * t) * envelope * 0.6 * Double(Int16.max)))
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + byteCount)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate) * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(byteCount)
        samples.forEach { append($0) }
        return data
    }
}
