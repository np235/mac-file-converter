import SwiftUI

/// Text sizes that all grow together when "Bigger text" is on.
enum AppText {
    case huge, title, heading, large, strong, body, small

    var size: CGFloat {
        switch self {
        case .huge: return 28
        case .title: return 20
        case .heading: return 16
        case .large: return 15
        case .strong: return 13
        case .body: return 13
        case .small: return 12
        }
    }

    var weight: Font.Weight {
        switch self {
        case .huge, .title, .heading: return .semibold
        case .strong: return .semibold
        default: return .regular
        }
    }
}

private struct AppFont: ViewModifier {
    @AppStorage("bigText") private var bigText = false
    let style: AppText
    let weight: Font.Weight?

    func body(content: Content) -> some View {
        content.font(.system(size: style.size * (bigText ? 1.35 : 1), weight: weight ?? style.weight))
    }
}

extension View {
    func appFont(_ style: AppText, weight: Font.Weight? = nil) -> some View {
        modifier(AppFont(style: style, weight: weight))
    }
}

func formatBytes(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}
