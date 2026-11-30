import ConverterEngine
import ServiceManagement
import SwiftUI

/// The three wheels and the key that opens each.
enum WheelRing: String, CaseIterable, Identifiable {
    case goals, tools, files
    var id: String { rawValue }

    var title: String {
        switch self {
        case .goals: return "Convert wheel"
        case .tools: return "Size and shape wheel"
        case .files: return "File actions wheel"
        }
    }
}

enum WheelKey: String, CaseIterable, Identifiable {
    case shift, command, control, option, off
    var id: String { rawValue }

    var title: String {
        switch self {
        case .shift: return "⇧ Shift"
        case .command: return "⌘ Command"
        case .control: return "⌃ Control"
        case .option: return "⌥ Option"
        case .off: return "Off"
        }
    }

    var flag: CGEventFlags? {
        switch self {
        case .shift: return .maskShift
        case .command: return .maskCommand
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .off: return nil
        }
    }
}

/// Choices that are remembered between launches.
@MainActor
final class AppSettings: ObservableObject {
    private let store = UserDefaults.standard

    @Published var bigText: Bool { didSet { store.set(bigText, forKey: "bigText") } }
    @Published var menuBarIcon: Bool { didSet { store.set(menuBarIcon, forKey: "menuBarIcon") } }
    @Published var wheelEnabled: Bool { didSet { store.set(wheelEnabled, forKey: "wheelEnabled") } }
    @Published var wheelKeys: [WheelRing: WheelKey] {
        didSet {
            for (ring, key) in wheelKeys { store.set(key.rawValue, forKey: "wheelKey.\(ring.rawValue)") }
        }
    }
    @Published var recipes: [Recipe] { didSet { save(recipes, "recipes") } }
    @Published var watchRules: [WatchRule] { didSet { save(watchRules, "watchRules") } }

    init() {
        store.register(defaults: ["menuBarIcon": true, "wheelEnabled": true])
        bigText = store.bool(forKey: "bigText")
        menuBarIcon = store.bool(forKey: "menuBarIcon")
        wheelEnabled = store.bool(forKey: "wheelEnabled")
        let fallback: [WheelRing: WheelKey] = [.goals: .shift, .tools: .command, .files: .control]
        wheelKeys = Dictionary(uniqueKeysWithValues: WheelRing.allCases.map { ring in
            let saved = UserDefaults.standard.string(forKey: "wheelKey.\(ring.rawValue)")
            return (ring, saved.flatMap(WheelKey.init) ?? fallback[ring]!)
        })
        recipes = Self.load("recipes") ?? []
        watchRules = Self.load("watchRules") ?? []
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
