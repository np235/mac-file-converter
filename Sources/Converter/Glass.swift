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

/// The see-through backdrop of windows.
struct WindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// A floating pane of Apple glass, for the corner notice.
struct GlassBackground: NSViewRepresentable {
    var radius: CGFloat

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            return glass
        }
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = Self.rounded(radius)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    /// A stretchable rounded rectangle, for older versions of macOS.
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

/// Apple's Liquid Glass on macOS 26 and later. Older versions get a look-alike.
private struct GlassCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat
    let active: Bool
    let lit: Bool
    let interactive: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(
                Glass.clear
                    .tint(active ? Color.brand.opacity(0.35) : lit ? Color.brand.opacity(0.14) : nil)
                    .interactive(interactive),
                in: shape)
        } else {
            let dark = scheme == .dark
            content
                .background {
                    ZStack {
                        shape.fill(Color.white.opacity(dark ? 0.08 : 0.5))
                        if active { shape.fill(Color.brand.opacity(0.25)) }
                        else if lit { shape.fill(Color.brand.opacity(0.1)) }
                    }
                }
                .overlay {
                    shape.strokeBorder(Color.white.opacity(dark ? 0.18 : 0.8), lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }
}

/// Lets neighbouring panes of glass be drawn together, as Apple recommends.
struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }
}

/// A white symbol on a blue disc, like an iPhone's icons.
struct IconBadge: View {
    let symbol: String
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.brand.gradient))
            .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// Blue symbol beside ordinary text.
struct BlueIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(Color.brand)
            configuration.title
        }
    }
}

extension View {
    /// - Parameters:
    ///   - active: tinted blue, for hover or a file held over it.
    ///   - interactive: reacts to presses, for glass that is a button.
    /// `active` is the strong blue (a file over it), `lit` a paler blue (the pointer over it).
    func glassCard(_ radius: CGFloat = 20, active: Bool = false, lit: Bool = false,
                   interactive: Bool = false) -> some View {
        modifier(GlassCard(radius: radius, active: active, lit: lit, interactive: interactive))
    }

    /// Round glass buttons for everything inside that doesn't choose its own style.
    /// Tickboxes get the button sounds too.
    func glassButtons() -> some View {
        Group {
            if #available(macOS 26.1, *) {
                soundButtonStyle(.glass(.clear)).buttonBorderShape(.capsule)
            } else if #available(macOS 26.0, *) {
                soundButtonStyle(.glass).buttonBorderShape(.capsule)
            } else {
                soundButtonStyle(.automatic)
            }
        }
        .toggleStyle(SoundToggleStyle())
    }

    /// The one blue button on a screen.
    @ViewBuilder
    func mainButton() -> some View {
        if #available(macOS 26.0, *) {
            soundButtonStyle(.glassProminent).buttonBorderShape(.capsule)
        } else {
            soundButtonStyle(.borderedProminent)
        }
    }

    /// For the root of a window: glass on a see-through backdrop. The blue comes
    /// from the app's accent colour; tinting here would fill every button blue.
    func glassWindow() -> some View {
        glassButtons()
            .background {
                ZStack {
                    WindowBackdrop()
                    GlassWash()
                }
                .ignoresSafeArea()
            }
    }

    /// Hides the system's focus outline around the big drop zone.
    @ViewBuilder
    func withoutFocusRing() -> some View {
        if #available(macOS 14.0, *) { focusEffectDisabled() } else { self }
    }
}

/// Soft blue light behind the glass, which also keeps words readable.
private struct GlassWash: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            (dark ? Color.black.opacity(0.30) : Color.white.opacity(0.34))
            RadialGradient(colors: [.brand.opacity(dark ? 0.34 : 0.26), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [.cyan.opacity(dark ? 0.16 : 0.18), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 480)
        }
    }
}
