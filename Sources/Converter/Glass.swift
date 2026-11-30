import AppKit
import SwiftUI

extension NSColor {
    /// The one accent colour, whatever the Mac's own accent is set to.
    static let brand = NSColor.systemBlue
}

extension Color {
    static let brand = Color(nsColor: .brand)
}

enum Theme {
    /// Makes switches, pickers and default buttons blue in this app only.
    static func useBlueControls() {
        UserDefaults.standard.set(4, forKey: "AppleAccentColor")
        UserDefaults.standard.set("0.698039 0.843137 1.000000 Blue", forKey: "AppleHighlightColor")
    }
}

/// The frosted, see-through backdrop of windows and notices.
struct GlassBackground: NSViewRepresentable {
    var radius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        if radius > 0 { view.maskImage = Self.rounded(radius) }
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    /// A stretchable rounded rectangle.
    private static func rounded(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A pane of glass: a faint fill with a bright top edge. Turns blue when active.
private struct GlassCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat
    let active: Bool
    let edge: Bool

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(LinearGradient(
                        colors: [.white.opacity(dark ? 0.11 : 0.60), .white.opacity(dark ? 0.04 : 0.32)],
                        startPoint: .top, endPoint: .bottom))
                    if active { shape.fill(Color.brand.opacity(0.20)) }
                }
                .shadow(color: .black.opacity(dark ? 0.18 : 0.07), radius: 6, y: 3)
            }
            .overlay {
                if edge {
                    shape.strokeBorder(
                        active ? AnyShapeStyle(Color.brand.opacity(0.75)) : AnyShapeStyle(LinearGradient(
                            colors: [.white.opacity(dark ? 0.28 : 0.95),
                                     dark ? .white.opacity(0.06) : .black.opacity(0.08)],
                            startPoint: .top, endPoint: .bottom)),
                        lineWidth: 1)
                    .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func glassCard(_ radius: CGFloat = 12, active: Bool = false, edge: Bool = true) -> some View {
        modifier(GlassCard(radius: radius, active: active, edge: edge))
    }

    /// For the root of a window: blue accents on a see-through backdrop.
    func glassWindow() -> some View {
        tint(.brand)
            .background {
                ZStack {
                    GlassBackground()
                    GlassWash()
                }
                .ignoresSafeArea()
            }
    }

    /// Hides the system's focus outline, which uses the Mac's accent colour.
    @ViewBuilder
    func withoutFocusRing() -> some View {
        if #available(macOS 14.0, *) { focusEffectDisabled() } else { self }
    }
}

/// A thin layer over the glass: keeps words readable on any desktop, with a hint of blue.
private struct GlassWash: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            (dark ? Color.black.opacity(0.35) : Color.white.opacity(0.35))
            LinearGradient(colors: [.brand.opacity(0.14), .clear, .brand.opacity(0.07)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// A small glass capsule with a blue icon, for the quieter actions.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration)
    }

    private struct Pill: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .labelStyle(PillLabelStyle())
                .appFont(.body, weight: .medium)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .glassCard(16, active: hovering || configuration.isPressed)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }

    private struct PillLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                configuration.icon.foregroundStyle(Color.brand)
                configuration.title
            }
        }
    }
}
