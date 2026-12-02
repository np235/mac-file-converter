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

        var body: some View {
            label
                .scaleEffect(isPressed && !still ? depth : 1)
                .brightness(isPressed ? -0.05 : 0)
                .animation(.spring(response: 0.16, dampingFraction: 0.52), value: isPressed)
        }
    }
}

/// Leans a little toward the pointer while it is over the button, as if pulled
/// by a magnet, and gives a tick as the pointer arrives: the "sticky" feel.
private struct Magnetic: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    /// How far it can lean, in points.
    let reach: CGFloat

    @State private var size: CGSize = .zero
    @State private var pull: CGSize = .zero
    @State private var inside = false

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
                    if !inside {
                        inside = true
                        Feedback.play(.buttonHover)
                    }
                    guard size.width > 0, size.height > 0 else { return }
                    let x = (point.x / size.width - 0.5) * 2
                    let y = (point.y / size.height - 0.5) * 2
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.7)) {
                        pull = CGSize(width: max(-1, min(1, x)) * reach, height: max(-1, min(1, y)) * reach * 0.6)
                    }
                case .ended:
                    inside = false
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { pull = .zero }
                }
            }
    }
}

extension View {
    /// Leans toward the pointer and ticks as it arrives.
    func magnetic(_ reach: CGFloat = 2) -> some View {
        modifier(Magnetic(reach: reach))
    }
}
