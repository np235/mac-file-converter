import AppKit
import ConverterEngine

/// A see-through window that can take keys without bringing the app forward.
private final class WheelPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Builds the choices for the dragged files and shows the wheel at the pointer.
@MainActor
final class WheelController {
    private let model: AppModel
    private let runner: QuickRunner
    private let view = WheelView(frame: NSRect(x: 0, y: 0, width: WheelView.side, height: WheelView.side))
    private var panel: NSPanel?
    private var ring: WheelRing?
    private var urls: [URL] = []

    init(model: AppModel, runner: QuickRunner) {
        self.model = model
        self.runner = runner
        view.close = { [weak self] in self?.close() }
    }

    var isOpen: Bool { panel?.isVisible == true }

    func show(_ ring: WheelRing, for urls: [URL], at point: CGPoint = NSEvent.mouseLocation) {
        // Tapping the same key again leaves the wheel as it is.
        if isOpen && ring == self.ring && urls == self.urls { return }
        self.urls = urls
        let (slices, heading) = content(ring, urls: urls)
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
        self.ring = ring
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(view)
    }

    func close() {
        panel?.orderOut(nil)
        ring = nil
    }

    private func makePanel() -> NSPanel {
        let panel = WheelPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = view
        return panel
    }

    // MARK: - Choices

    /// At most eight, so each stays big enough to hit.
    func content(_ ring: WheelRing, urls: [URL]) -> ([WheelSlice], String) {
        let batches = try? Engine.batches(for: urls)
        let batch = batches?.count == 1 ? batches?.first : nil
        let heading = batch.map { $0.kind.title(count: $0.urls.count).capitalizedFirst }
            ?? "\(urls.count) item\(urls.count == 1 ? "" : "s")"
        let more = WheelSlice(title: batch == nil ? "Open in Converter" : "More choices",
                              symbol: "ellipsis.circle") { [weak self] urls in
            self?.model.showWindow()
            self?.model.open(urls)
        }

        if ring == .files { return (fileSlices(more), heading) }
        guard let batch else {
            return (fileSlices(more), batches == nil ? "Can't convert these" : "Mixed files")
        }

        let all = Engine.goals(for: batch)
        var goals: [Goal]
        if ring == .tools {
            let ids = ["email", "small", "pdf-email", "pdf-small", "video-smaller", "video-email",
                       "audio-small", "target", "rotate-left", "rotate-right", "crop", "square",
                       "wide", "split", "pages", "gif"]
            goals = ids.compactMap { id in all.first { $0.id == id } }
        } else {
            goals = all.filter(\.isMain)
        }

        var slices: [WheelSlice] = goals.map { goal in slice(goal, batch) }
        if ring == .goals {
            slices += model.settings.recipes.filter { $0.kind == batch.kind }.prefix(2).map { recipe in
                WheelSlice(title: recipe.name, symbol: "wand.and.stars") { [weak self] urls in
                    guard let current = self?.matching(urls, batch) else { return }
                    self?.runner.run(recipe, on: current)
                }
            }
        }
        if slices.count > 7 {
            // Recipes the user made are kept over built-in choices.
            let recipes = slices.suffix(from: goals.count)
            slices = Array(slices.prefix(7 - recipes.count)) + recipes
        }
        return (slices + [more], heading)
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
        WheelSlice(title: goal.title, symbol: goal.symbol, estimate: {
            await Engine.estimatedSize(goal, on: batch).map { "About \(formatBytes($0))" }
        }) { [weak self] urls in
            guard let self, let current = matching(urls, batch) else { return }
            if goal.interaction == .none {
                runner.run(goal, on: current)
            } else {
                // Needs a question answered, so it continues in the window.
                model.showWindow()
                model.select(goal, on: current)
            }
        }
    }

    private func fileSlices(_ more: WheelSlice) -> [WheelSlice] {
        [
            WheelSlice(title: "AirDrop", symbol: "airplayaudio") { [weak self] urls in
                NSApp.activate(ignoringOtherApps: true)
                if let airdrop = NSSharingService(named: .sendViaAirDrop), airdrop.canPerform(withItems: urls) {
                    airdrop.perform(withItems: urls)
                } else {
                    self?.runner.say("AirDrop isn't available", "Check that Wi-Fi and Bluetooth are on.")
                }
            },
            WheelSlice(title: "Copy location", symbol: "link") { [weak self] urls in
                let text = urls.map { $0.isFileURL ? $0.path : $0.absoluteString }.joined(separator: "\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self?.runner.say("Location copied", "Paste it wherever you need it.")
            },
            WheelSlice(title: "Copy file", symbol: "doc.on.doc") { [weak self] urls in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(urls as [NSURL])
                self?.runner.say("Copied", "Paste into a folder, email or message.")
            },
            WheelSlice(title: "Show in folder", symbol: "folder") { urls in
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            },
            more,
        ]
    }
}
