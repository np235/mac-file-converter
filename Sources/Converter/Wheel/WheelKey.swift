import CoreGraphics

/// A key that opens a wheel when tapped during a drag.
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

    /// The two wheels never share a key. If they would, the one that wasn't just
    /// chosen moves to the first free key.
    static func distinct(keep chosen: WheelKey, other: WheelKey) -> WheelKey {
        guard other == chosen else { return other }
        return allCases.first { $0 != chosen }!
    }
}

/// Which wheel a key opens.
enum WheelMode: Equatable {
    /// File types, plus "Open app".
    case convert
    /// AirDrop, Copy, Move, Copy Path, Terminal.
    case actions
}
