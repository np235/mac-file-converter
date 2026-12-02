import SwiftUI

/// Sinks in while pressed and springs back out: the "clicky" feel.
struct PressStyle: ButtonStyle {
    var depth: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        Pressed(label: configuration.label, isPressed: configuration.isPressed, depth: depth)
    }

    private struct Pressed<Label: View>: View {
        @Environment(\.accessibilityReduceMotion) private var still
        let label: Label
        let isPressed: Bool
        let depth: CGFloat

        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            label
                .scaleEffect(isPressed && !still ? depth : 1)
                .brightness(isPressed ? -0.05 : 0)
                .animation(.spring(response: 0.16, dampingFraction: 0.52), value: isPressed)
                // The button sounds: a tick on arriving, a pop on pressing.
                .hoverTick(isEnabled)
                .onChange(of: isPressed) { pressed in
                    if pressed { Feedback.play(.buttonPress) }
                }
        }
    }
}

/// Leans a little toward the pointer while it is over the button, as if pulled
/// by a magnet: the "sticky" feel.
private struct Magnetic: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    /// How far it can lean, in points.
    let reach: CGFloat

    @State private var size: CGSize = .zero
    @State private var pull: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .offset(still ? .zero : pull)
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { size = proxy.size }
                    .onChange(of: proxy.size) { size = $0 }
            })
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    guard size.width > 0, size.height > 0 else { return }
                    let x = (point.x / size.width - 0.5) * 2
                    let y = (point.y / size.height - 0.5) * 2
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.7)) {
                        pull = CGSize(width: max(-1, min(1, x)) * reach, height: max(-1, min(1, y)) * reach * 0.6)
                    }
                case .ended:
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { pull = .zero }
                }
            }
    }
}

extension View {
    /// Leans toward the pointer.
    func magnetic(_ reach: CGFloat = 2) -> some View {
        modifier(Magnetic(reach: reach))
    }
}

// MARK: - Button sounds

private struct ButtonSoundsOff: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// For a button that makes its own sound, such as one that previews a sound.
    var buttonSoundsOff: Bool {
        get { self[ButtonSoundsOff.self] }
        set { self[ButtonSoundsOff.self] = newValue }
    }
}

/// Wraps any button style so the button ticks when the pointer arrives and plays the
/// press sound when chosen. Every button style in the app goes through this (see
/// `soundButtonStyle`, `glassButtons` and `mainButton`), so no button is left silent.
struct SoundButtonStyle<Inner: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let inner: Inner

    func makeBody(configuration: Configuration) -> some View {
        Sounding(configuration: configuration, inner: inner)
    }

    private struct Sounding: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.buttonSoundsOff) private var soundsOff
        let configuration: Configuration
        let inner: Inner

        var body: some View {
            Button(role: configuration.role) {
                if !soundsOff { Feedback.play(.buttonPress) }
                configuration.trigger()
            } label: {
                configuration.label
            }
            .buttonStyle(inner)
            .hoverTick(isEnabled && !soundsOff)
        }
    }
}

/// Tickboxes tick on hover and play the press sound when clicked.
struct SoundToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Sounding(configuration: configuration)
    }

    private struct Sounding: View {
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration

        var body: some View {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.checkbox)
                .hoverTick(isEnabled)
                .simultaneousGesture(TapGesture().onEnded {
                    if isEnabled { Feedback.play(.buttonPress) }
                })
        }
    }
}

extension View {
    /// A button style that also plays the button sounds.
    func soundButtonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View {
        buttonStyle(SoundButtonStyle(inner: style))
    }

    /// Ticks once when the pointer arrives. Also for controls that aren't buttons (tabs).
    func hoverTick(_ isOn: Bool = true) -> some View {
        modifier(HoverTick(isOn: isOn))
    }
}

/// The tick as the pointer arrives, once per visit.
private struct HoverTick: ViewModifier {
    let isOn: Bool
    @State private var inside = false

    func body(content: Content) -> some View {
        content.onContinuousHover { phase in
            switch phase {
            case .active:
                guard !inside else { return }
                inside = true
                if isOn { Feedback.play(.buttonHover) }
            case .ended:
                inside = false
            }
        }
    }
}
