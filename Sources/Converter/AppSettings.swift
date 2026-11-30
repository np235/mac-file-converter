import ConverterEngine
import ServiceManagement
import SwiftUI

/// The key that opens the wheel.
enum WheelKey: String, CaseIterable, Identifiable {
    case shift, command, control, option
    var id: String { rawValue }

    var title: String {
        switch self {
        case .shift: return "⇧ Shift"
        case .command: return "⌘ Command"
        case .control: return "⌃ Control"
        case .option: return "⌥ Option"
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .shift: return .maskShift
        case .command: return .maskCommand
        case .control: return .maskControl
        case .option: return .maskAlternate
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
    @Published var wheelKey: WheelKey { didSet { store.set(wheelKey.rawValue, forKey: "wheelKey") } }
    @Published var recipes: [Recipe] { didSet { save(recipes, "recipes") } }
    @Published var watchRules: [WatchRule] { didSet { save(watchRules, "watchRules") } }

    init() {
        store.register(defaults: ["menuBarIcon": true, "wheelEnabled": true])
        bigText = store.bool(forKey: "bigText")
        menuBarIcon = store.bool(forKey: "menuBarIcon")
        wheelEnabled = store.bool(forKey: "wheelEnabled")
        wheelKey = store.string(forKey: "wheelKey").flatMap(WheelKey.init) ?? .shift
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
