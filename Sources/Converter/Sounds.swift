import AppKit
import AVFoundation

/// The sets of sounds to choose from in Settings.
enum SoundStyle: String, CaseIterable, Identifiable {
    case soft, glass, macTink, macPop
    var id: String { rawValue }

    var title: String {
        switch self {
        case .soft: return "Soft click"
        case .glass: return "Glass tap"
        case .macTink: return "Mac sounds: Tink and Pop"
        case .macPop: return "Mac sounds: Pop and Glass"
        }
    }

    var detail: String {
        switch self {
        case .soft: return "Made by Converter. A muted tick and a round pop."
        case .glass: return "Made by Converter. A bright tap and a little chime."
        case .macTink, .macPop: return "The Mac's own sounds."
        }
    }

    /// For the Mac's own sounds: the file names in /System/Library/Sounds.
    fileprivate var systemNames: (hover: String, confirm: String)? {
        switch self {
        case .macTink: return ("Tink", "Pop")
        case .macPop: return ("Pop", "Glass")
        default: return nil
        }
    }
}

/// Which app "Terminal" opens.
enum TerminalApp: String, CaseIterable, Identifiable {
    case terminal, iTerm
    var id: String { rawValue }
    var title: String { self == .terminal ? "Terminal" : "iTerm2" }
    var bundleID: String { self == .terminal ? "com.apple.Terminal" : "com.googlecode.iterm2" }

    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var isInstalled: Bool { appURL != nil }
}

/// A sound and, on a trackpad, a tap you can feel. For the pointer moving onto
/// something, and for a choice being made.
@MainActor
enum Feedback {
    static func hover() {
        Sounds.shared.play(.hover)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    static func confirm() {
        Sounds.shared.play(.confirm)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}

/// Plays the short interface sounds. Quiet, never more than one per moment, and
/// silent when switched off, when the Mac is muted or when there's no speaker.
@MainActor
final class Sounds {
    static let shared = Sounds()

    enum Kind { case hover, confirm }

    /// Read from Settings each time, so changes apply at once.
    var isOn: () -> Bool = { true }
    var style: () -> SoundStyle = { .soft }
    var volume: () -> Double = { 0.5 }

    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayer = 0
    private var buffers: [SoundStyle: (hover: AVAudioPCMBuffer, confirm: AVAudioPCMBuffer)] = [:]
    private var lastPlayed: [Kind: Date] = [:]
    private var lastFailure: Date?
    private var idle: Timer?
    /// How many sounds were really started, for checks.
    private(set) var playedCount = 0

    private init() {
        // A speaker plugged in or taken out stops the engine. The next sound starts it again.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutDown() }
        }
    }

    /// Loads the sounds early, so the first one isn't late.
    func prepare() {
        guard isOn() else { return }
        _ = sounds(for: style())
    }

    func play(_ kind: Kind, style chosen: SoundStyle? = nil, force: Bool = false) {
        guard force || (isOn() && interfaceSoundsAllowed) else { return }
        let now = Date()
        // Never a burst of sounds, however fast the pointer moves.
        let gap = kind == .hover ? 0.045 : 0.12
        if let last = lastPlayed[kind], now.timeIntervalSince(last) < gap { return }
        lastPlayed[kind] = now
        guard let set = sounds(for: chosen ?? style()), let engine = runningEngine() else { return }
        let player = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        // Hover sounds are softer than the sound of choosing.
        player.volume = Float(max(0, min(1, volume()))) * (kind == .hover ? 0.32 : 0.6)
        player.scheduleBuffer(kind == .hover ? set.hover : set.confirm, at: nil, options: .interrupts)
        if engine.isRunning { player.play() }
        playedCount += 1
        stayAwake()
    }

    /// The Mac's "Play user interface sound effects" setting.
    private var interfaceSoundsAllowed: Bool {
        let settings = UserDefaults.standard.persistentDomain(forName: "com.apple.systemsound")
        return (settings?["com.apple.sound.uiaudio.enabled"] as? Int) != 0
    }

    // MARK: - Engine

    private func runningEngine() -> AVAudioEngine? {
        if let engine, engine.isRunning { return engine }
        // After a failure (no speaker, for example), waits before trying again.
        if let lastFailure, Date().timeIntervalSince(lastFailure) < 2 { return nil }
        let engine = self.engine ?? makeEngine()
        do {
            try engine.start()
            self.engine = engine
            return engine
        } catch {
            lastFailure = Date()
            shutDown()
            return nil
        }
    }

    private func makeEngine() -> AVAudioEngine {
        let engine = AVAudioEngine()
        players = (0..<4).map { _ in
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            return player
        }
        nextPlayer = 0
        engine.prepare()
        return engine
    }

    /// The engine keeps the speaker busy, so it stops after a few quiet seconds.
    private func stayAwake() {
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutDown() }
        }
    }

    private func shutDown() {
        idle?.invalidate()
        idle = nil
        players.forEach { $0.stop() }
        engine?.stop()
        engine = nil
        players = []
    }

    // MARK: - Making the sounds

    /// One sound, for checks and for saving samples.
    func buffer(_ kind: Kind, style: SoundStyle) -> AVAudioPCMBuffer? {
        sounds(for: style).map { kind == .hover ? $0.hover : $0.confirm }
    }

    private func sounds(for style: SoundStyle) -> (hover: AVAudioPCMBuffer, confirm: AVAudioPCMBuffer)? {
        if let found = buffers[style] { return found }
        let made: (AVAudioPCMBuffer, AVAudioPCMBuffer)?
        if let names = style.systemNames {
            if let hover = load(names.hover), let confirm = load(names.confirm) {
                made = (hover, confirm)
            } else {
                made = nil
            }
        } else {
            made = style == .soft ? (softTick(), softPop()) : (glassTap(), glassChime())
        }
        guard let made else { return nil }
        buffers[style] = (made.0, made.1)
        return buffers[style]
    }

    private func load(_ name: String) -> AVAudioPCMBuffer? {
        let url = URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff")
        guard let file = try? AVAudioFile(forReading: url),
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: source)) != nil,
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return nil }
        let ratio = format.sampleRate / file.processingFormat.sampleRate
        guard let output = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(Double(source.frameLength) * ratio) + 1024)
        else { return nil }
        var given = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if given {
                status.pointee = .endOfStream
                return nil
            }
            given = true
            status.pointee = .haveData
            return source
        }
        guard error == nil, output.frameLength > 0 else { return nil }
        trimSilence(output)
        return output
    }

    /// The Mac's sound files end in a long quiet tail. Cutting it keeps quick sounds quick.
    private func trimSilence(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let count = Int(buffer.frameLength)
        var last = 0
        for frame in 0..<count where abs(channels[0][frame]) > 0.003 || abs(channels[1][frame]) > 0.003 {
            last = frame
        }
        let keep = min(count, last + Int(format.sampleRate * 0.01))
        let fade = min(keep, Int(format.sampleRate * 0.008))
        for frame in (keep - fade)..<keep {
            let gain = Float(keep - frame) / Float(fade)
            channels[0][frame] *= gain
            channels[1][frame] *= gain
        }
        buffer.frameLength = AVAudioFrameCount(max(1, keep))
    }

    /// Fills a buffer from a function of time in seconds, gently faded in and out.
    private func synth(seconds: Double, _ wave: (Double) -> Double) -> AVAudioPCMBuffer {
        let rate = format.sampleRate
        let count = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let fadeIn = 0.0015, fadeOut = 0.006
        for frame in 0..<Int(count) {
            let time = Double(frame) / rate
            var value = wave(time)
            value *= min(1, time / fadeIn) * min(1, (seconds - time) / fadeOut)
            let sample = Float(max(-1, min(1, value)))
            buffer.floatChannelData![0][frame] = sample
            buffer.floatChannelData![1][frame] = sample
        }
        return buffer
    }

    private func softTick() -> AVAudioPCMBuffer {
        // A short woody tick: a low thump with a little click on top.
        synth(seconds: 0.035) { t in
            0.55 * sin(2 * .pi * 1_150 * t) * exp(-t / 0.006)
                + 0.35 * sin(2 * .pi * 380 * t) * exp(-t / 0.012)
        }
    }

    private func softPop() -> AVAudioPCMBuffer {
        // A round pop whose note rises, like a bubble.
        synth(seconds: 0.14) { t in
            let phase = 2 * .pi * (520 * t + 2_400 * t * t)
            return 0.6 * sin(phase) * exp(-t / 0.045) + 0.25 * sin(2 * .pi * 180 * t) * exp(-t / 0.02)
        }
    }

    private func glassTap() -> AVAudioPCMBuffer {
        // A bright tap with a bell-like ring.
        synth(seconds: 0.06) { t in
            0.4 * sin(2 * .pi * 2_637 * t) * exp(-t / 0.012)
                + 0.2 * sin(2 * .pi * 3_951 * t) * exp(-t / 0.008)
        }
    }

    private func glassChime() -> AVAudioPCMBuffer {
        // Two notes a fifth apart, the second just after the first.
        synth(seconds: 0.32) { t in
            let first = 0.4 * sin(2 * .pi * 1_319 * t) * exp(-t / 0.09)
            let later = max(0, t - 0.055)
            let second = t < 0.055 ? 0 : 0.35 * sin(2 * .pi * 1_976 * later) * exp(-later / 0.11)
            return first + second
        }
    }
}
