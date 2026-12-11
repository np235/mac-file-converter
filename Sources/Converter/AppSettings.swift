import ConverterEngine
import ServiceManagement
import SwiftUI

/// Choices that are remembered between launches.
@MainActor
final class AppSettings: ObservableObject {
    private let store = UserDefaults.standard

    @Published var bigText: Bool { didSet { store.set(bigText, forKey: "bigText") } }
    @Published var menuBarIcon: Bool { didSet { store.set(menuBarIcon, forKey: "menuBarIcon") } }
    @Published var wheelEnabled: Bool { didSet { store.set(wheelEnabled, forKey: "wheelEnabled") } }
    /// Opens the wheel of file types.
    @Published var wheelKey: WheelKey {
        didSet {
            // Two wheels on one key: the other wheel takes this one's old key.
            if actionsKey == wheelKey { actionsKey = WheelKey.distinct(keep: wheelKey, other: oldValue) }
            store.set(wheelKey.rawValue, forKey: "wheelKey")
        }
    }
    @Published var actionsEnabled: Bool { didSet { store.set(actionsEnabled, forKey: "actionsEnabled") } }
    /// ⌘X in Finder cuts the selected files, with no wheel.
    @Published var cutShortcut: Bool { didSet { store.set(cutShortcut, forKey: "cutShortcut") } }
    /// Opens the wheel of file actions.
    @Published var actionsKey: WheelKey {
        didSet {
            if wheelKey == actionsKey { wheelKey = WheelKey.distinct(keep: actionsKey, other: oldValue) }
            store.set(actionsKey.rawValue, forKey: "actionsKey")
        }
    }
    @Published var soundsOn: Bool { didSet { store.set(soundsOn, forKey: "soundsOn") } }
    /// The types chosen for the file type wheel, by kind of file. Kinds not listed use
    /// the standard eight.
    @Published var wheelTypes: [FileKind: [String]] { didSet { save(wheelTypes, "wheelTypes") } }
    /// What each moment plays. Moments not listed use their standard sound.
    @Published var soundMoments: [SoundMoment: SoundSetting] { didSet { save(soundMoments, "soundMoments") } }
    @Published var terminal: TerminalApp { didSet { store.set(terminal.rawValue, forKey: "terminal") } }
    @Published var recipes: [Recipe] { didSet { save(recipes, "recipes") } }
    @Published var watchRules: [WatchRule] { didSet { save(watchRules, "watchRules") } }

    init() {
        store.register(defaults: ["menuBarIcon": true, "wheelEnabled": true, "actionsEnabled": true,
                                  "soundsOn": true, "cutShortcut": true])
        bigText = store.bool(forKey: "bigText")
        menuBarIcon = store.bool(forKey: "menuBarIcon")
        wheelEnabled = store.bool(forKey: "wheelEnabled")
        let wheel = store.string(forKey: "wheelKey").flatMap(WheelKey.init) ?? .shift
        wheelKey = wheel
        actionsEnabled = store.bool(forKey: "actionsEnabled")
        cutShortcut = store.bool(forKey: "cutShortcut")
        // An old setting may already use Command for the file type wheel.
        actionsKey = WheelKey.distinct(keep: wheel,
                                       other: store.string(forKey: "actionsKey").flatMap(WheelKey.init) ?? .command)
        soundsOn = store.bool(forKey: "soundsOn")
        // Older versions had one style and one volume for every sound.
        store.removeObject(forKey: "soundStyle")
        store.removeObject(forKey: "soundVolume")
        soundMoments = Self.load("soundMoments") ?? [:]
        wheelTypes = Self.load("wheelTypes") ?? [:]
        terminal = store.string(forKey: "terminal").flatMap(TerminalApp.init) ?? .terminal
        recipes = Self.load("recipes") ?? []
        watchRules = Self.load("watchRules") ?? []
    }

    /// One moment's sound, as a binding for Settings.
    func sound(_ moment: SoundMoment) -> SoundSetting { soundMoments[moment] ?? moment.standard }
    func setSound(_ moment: SoundMoment, _ change: (inout SoundSetting) -> Void) {
        var setting = sound(moment)
        change(&setting)
        soundMoments[moment] = setting
    }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        store.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
