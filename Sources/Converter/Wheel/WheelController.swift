import AppKit
import ConverterEngine

/// A see-through window that can take keys without bringing the app forward.
private final class WheelPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Shows the wheel of file types at the pointer.
@MainActor
final class WheelController {
    private let runner: QuickRunner
    private let view = WheelView(frame: NSRect(x: 0, y: 0, width: WheelView.side, height: WheelView.side))
    private var panel: NSPanel?
    private var urls: [URL] = []

    init(runner: QuickRunner) {
        self.runner = runner
        view.close = { [weak self] in self?.close() }
    }

    var isOpen: Bool { panel?.isVisible == true }

    func show(for urls: [URL], at point: CGPoint = NSEvent.mouseLocation) {
        // Tapping the key again leaves the wheel as it is.
        if isOpen && urls == self.urls { return }
        self.urls = urls
        let (slices, heading) = content(for: urls)
        guard !slices.isEmpty else {
            close()
            runner.say(heading, "Drag one type of file at a time, or open them in Converter.")
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        view.show(slices, heading: heading, urls: urls)

        if !isOpen {
            let side = WheelView.side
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
        panel.invalidateShadow()
        panel.makeKey()
        panel.makeFirstResponder(view)
    }

    func close() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = WheelPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.acceptsMouseMovedEvents = true

        // Frosted glass behind, drawing and dropping on top.
        let holder = NSView(frame: view.frame)
        holder.addSubview(WheelView.glass())
        holder.addSubview(view)
        panel.contentView = holder
        return panel
    }

    // MARK: - Choices

    /// The file types these files can become, and a few words about what is being dragged.
    /// No slices means the wheel can't help.
    func content(for urls: [URL]) -> ([WheelSlice], String) {
        guard let batches = try? Engine.batches(for: urls) else { return ([], "Can't convert these") }
        guard batches.count == 1, let batch = batches.first else { return ([], "Mixed files") }

        let slices = Engine.formatChoices(for: batch).map { goal in slice(goal, batch) }
        return (slices, batch.kind.title(count: batch.urls.count).capitalizedFirst)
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
