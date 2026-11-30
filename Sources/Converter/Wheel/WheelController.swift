import AppKit
import ConverterEngine

/// A see-through window that can take keys without bringing the app forward.
private final class WheelPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Shows the wheel of file types at the pointer.
@MainActor
final class WheelController {
    private let model: AppModel
    private let runner: QuickRunner
    private let view = WheelView(frame: NSRect(x: 0, y: 0, width: WheelView.side, height: WheelView.side))
    private var panel: NSPanel?
    private var urls: [URL] = []

    init(model: AppModel, runner: QuickRunner) {
        self.model = model
        self.runner = runner
        view.close = { [weak self] in self?.close() }
    }

    var isOpen: Bool { panel?.isVisible == true }

    func show(for urls: [URL], at point: CGPoint = NSEvent.mouseLocation) {
        // Tapping the key again leaves the wheel as it is.
        if isOpen && urls == self.urls { return }
        self.urls = urls
        let (slices, heading) = content(for: urls)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        view.show(slices, heading: heading, urls: urls)

        if !isOpen {
            let side = WheelView.side + WheelView.margin * 2
            var origin = CGPoint(x: point.x - side / 2, y: point.y - side / 2)
            let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
            if let area = screen?.visibleFrame {
                // Keeps the whole wheel on screen.
                origin.x = min(max(origin.x, area.minX), area.maxX - side)
                origin.y = min(max(origin.y, area.minY), area.maxY - side)
            }
            panel.setFrameOrigin(origin)
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(view)
    }

    func close() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let content = WheelView.onGlass(view)
        let panel = WheelPanel(contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The glass casts its own shadow.
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = content
        return panel
    }

    // MARK: - Choices

    /// The file types these files can become, then "Open app", and a few words
    /// about what is being dragged.
    func content(for urls: [URL]) -> ([WheelSlice], String) {
        let open = WheelSlice(title: "Open app", symbol: "arrow.up.forward.app") { [weak self] urls in
            self?.openApp(urls)
        }
        guard let batches = try? Engine.batches(for: urls) else { return ([open], "Can't convert these") }
        guard batches.count == 1, let batch = batches.first else { return ([open], "Mixed files") }

        let slices = Engine.formatChoices(for: batch).map { goal in slice(goal, batch) }
        return (slices + [open], batch.kind.title(count: batch.urls.count).capitalizedFirst)
    }

    /// Goes straight to the window with these files loaded.
    private func openApp(_ urls: [URL]) {
        model.showWindow()
        if model.isBusy {
            runner.say("Converter is busy", "Wait for the current job, then try again.")
        } else {
            model.open(urls)
        }
    }

    /// The dropped files of the kind this choice was made for. Dropping a
    /// different kind onto a wheel that is already open does nothing but explain.
    private func matching(_ urls: [URL], _ batch: Batch) -> Batch? {
        // Dropped folders are opened up here.
        if let found = try? Engine.batches(for: urls).first(where: { $0.kind == batch.kind }) {
            return found
        }
        runner.say("That choice is for something else",
                   "Tap the wheel key again while dragging to see choices for this file.")
        return nil
    }

    private func slice(_ goal: Goal, _ batch: Batch) -> WheelSlice {
        WheelSlice(title: goal.title, estimate: {
            await Engine.estimatedSize(goal, on: batch).map { "About \(formatBytes($0))" }
        }) { [weak self] urls in
            guard let self, let current = matching(urls, batch) else { return }
            runner.run(goal, on: current)
        }
    }
}
