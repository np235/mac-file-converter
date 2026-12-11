import AppKit
import SwiftUI

/// The strip at the bottom of the screen that says what is cut and what to do next.
/// It stays for as long as the cut is waiting.
@MainActor
final class CutBanner {
    final class Words: ObservableObject {
        @Published var symbol = "scissors"
        @Published var title = ""
        @Published var detail = ""
        @Published var canCancel = false
        @Published var needsAccess = false
    }

    private let words = Words()
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?
    var cancel: () -> Void = {}

    func waiting(_ what: String, allowed: Bool) {
        show("scissors", "Cut \(what)",
             allowed ? "Open a folder, then press ⌘V or right-click and choose Paste Item."
                     : "Allow Converter in \(CutKeys.settingsName) first. If it's on, remove and re-add it.",
             canCancel: true, needsAccess: !allowed)
    }

    func moved(_ what: String) {
        show("checkmark.circle.fill", "Moved \(what)", "⌘Z in Finder puts it back.", seconds: 4)
    }

    func forgotten() {
        show("xmark.circle", "Cut cancelled", "You copied something else, so nothing will move.", seconds: 3)
    }

    func hide() {
        hiding?.cancel()
        panel?.orderOut(nil)
    }

    private func show(_ symbol: String, _ title: String, _ detail: String, canCancel: Bool = false,
                      needsAccess: Bool = false, seconds: Double? = nil) {
        words.symbol = symbol
        words.title = title
        words.detail = detail
        words.canCancel = canCancel
        words.needsAccess = needsAccess

        let panel = self.panel ?? makePanel()
        self.panel = panel
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(CGPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 24))
        }
        panel.orderFrontRegardless()

        hiding?.cancel()
        guard let seconds else { return }
        hiding = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            if !Task.isCancelled { hide() }
        }
    }

    private func makePanel() -> NSPanel {
        let view = CutBannerView(words: words, cancel: { [weak self] in self?.cancel() },
                                 allow: { CutKeys.askToBeAllowed() })
        let size = NSSize(width: CutBannerView.width, height: CutBannerView.height)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("cut-banner")
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Drawn as active, or its buttons look switched off.
        panel.contentView = ClickThroughHost(rootView: view.environment(\.controlActiveState, .key))
        return panel
    }
}

/// Takes clicks straight away, though the strip never comes to the front.
private final class ClickThroughHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct CutBannerView: View {
    @ObservedObject var words: CutBanner.Words
    let cancel: () -> Void
    let allow: () -> Void

    static let width: CGFloat = 520
    static let height: CGFloat = 78

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: words.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.brand)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(words.title).appFont(.strong).lineLimit(1).truncationMode(.middle)
                Text(words.detail)
                    .appFont(.small)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if words.needsAccess { Button("Allow…", action: allow).withoutFocusRing() }
            if words.canCancel { Button("Cancel", action: cancel).withoutFocusRing() }
        }
        .padding(.horizontal, 20)
        .frame(width: Self.width, height: Self.height)
        .background(GlassBackground(radius: 28))
        .glassButtons()
    }
}
