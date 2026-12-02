import AppKit
import AVFoundation
import os

/// One sound the user can pick. Four are made by Converter, the rest are the Mac's own.
enum SoundChoice: String, CaseIterable, Identifiable, Codable {
    case softTick, softPop, glassTap, glassChime
    case tink, pop, glass, ping, purr, morse, bottle, frog, funk, blow, basso, hero, submarine, sosumi
    var id: String { rawValue }

    var title: String {
        switch self {
        case .softTick: return "Soft tick"
        case .softPop: return "Soft pop"
        case .glassTap: return "Glass tap"
        case .glassChime: return "Glass chime"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    /// Made by Converter, as opposed to one of the Mac's sounds.
    var isMade: Bool { [.softTick, .softPop, .glassTap, .glassChime].contains(self) }

    /// The file name in /System/Library/Sounds.
    fileprivate var systemName: String? { isMade ? nil : title }
}

/// A moment that can make a sound. Each has its own switch, sound and volume.
enum SoundMoment: String, CaseIterable, Identifiable, Codable {
    case wheelHover, wheelChoose, wheelOpen, buttonHover, buttonPress, done
    var id: String { rawValue }

    var title: String {
        switch self {
        case .wheelHover: return "Moving over the wheel"
        case .wheelChoose: return "Choosing on the wheel"
        case .wheelOpen: return "The wheel opening"
        case .buttonHover: return "Moving over a button"
        case .buttonPress: return "Pressing a button"
        case .done: return "A conversion finishing"
        }
    }

    /// Plays very often, so it is kept short and never piles up.
    var isFrequent: Bool { self == .wheelHover || self == .buttonHover }

    var standard: SoundSetting {
        switch self {
        case .wheelHover, .buttonHover: return SoundSetting(isOn: true, sound: .softTick, volume: 0.5)
        case .wheelChoose, .buttonPress: return SoundSetting(isOn: true, sound: .softPop, volume: 0.5)
        case .wheelOpen: return SoundSetting(isOn: false, sound: .glassTap, volume: 0.4)
        case .done: return SoundSetting(isOn: false, sound: .glassChime, volume: 0.5)
        }
    }
}

/// What one moment plays.
struct SoundSetting: Codable, Equatable {
    var isOn: Bool
    var sound: SoundChoice
    /// 0 to 1.
    var volume: Double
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

/// A sound and, on a trackpad, a tap you can feel.
@MainActor
enum Feedback {
    /// Read with: log stream --level debug --predicate 'category == "Feedback"'
    private static let log = Logger(subsystem: "local.converter.app", category: "Feedback")

    static func play(_ moment: SoundMoment) {
        log.debug("\(moment.rawValue, privacy: .public)")
        Sounds.shared.play(moment)
        switch moment {
        case .wheelHover, .buttonHover:
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        case .wheelChoose, .buttonPress:
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        case .wheelOpen, .done:
            break
        }
    }
}

/// Plays the short interface sounds. Quiet, never a burst, and silent when switched
/// off, when the Mac's interface sounds are off, or when there's no speaker.
@MainActor
final class Sounds {
    static let shared = Sounds()

    /// Read from Settings each time, so changes apply at once.
    var isOn: () -> Bool = { true }
    var setting: (SoundMoment) -> SoundSetting = { $0.standard }

    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayer = 0
    private var buffers: [SoundChoice: AVAudioPCMBuffer] = [:]
    private var lastPlayed: [SoundMoment: Date] = [:]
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

    /// Loads the sounds in use early, so the first one isn't late.
    func prepare() {
        guard isOn() else { return }
        for moment in SoundMoment.allCases where setting(moment).isOn { _ = buffer(setting(moment).sound) }
    }

    /// Plays a moment's sound, if it is switched on.
    func play(_ moment: SoundMoment) {
        let chosen = setting(moment)
        guard isOn(), chosen.isOn, interfaceSoundsAllowed else { return }
        let now = Date()
        // Never a burst of sounds, however fast the pointer moves.
        let gap = moment.isFrequent ? 0.045 : 0.12
        if let last = lastPlayed[moment], now.timeIntervalSince(last) < gap { return }
        lastPlayed[moment] = now
        start(chosen.sound, volume: chosen.volume, frequent: moment.isFrequent)
    }

    /// For the play buttons in Settings: plays even when switched off.
    func preview(_ sound: SoundChoice, volume: Double, frequent: Bool) {
        start(sound, volume: volume, frequent: frequent)
    }

    private func start(_ sound: SoundChoice, volume: Double, frequent: Bool) {
        guard let buffer = buffer(sound), let engine = runningEngine() else { return }
        let player = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        // Sounds that play often are softer.
        player.volume = Float(max(0, min(1, volume))) * (frequent ? 0.4 : 0.7)
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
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

    /// One sound, made or loaded once and kept. nil if a Mac sound file is missing.
    func buffer(_ sound: SoundChoice) -> AVAudioPCMBuffer? {
        if let found = buffers[sound] { return found }
        let made: AVAudioPCMBuffer?
        switch sound {
        case .softTick: made = softTick()
        case .softPop: made = softPop()
        case .glassTap: made = glassTap()
        case .glassChime: made = glassChime()
        default: made = sound.systemName.flatMap(load)
        }
        buffers[sound] = made
        return made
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
