import AppKit
import ConverterEngine

/// A see-through window that can take keys without bringing the app forward.
private final class WheelPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Shows a wheel at the pointer: file types, or file actions.
@MainActor
final class WheelController {
    private let model: AppModel
    private let runner: QuickRunner
    private let actions: FileActionRunner
    private let view = WheelView(frame: NSRect(x: 0, y: 0, width: WheelView.side, height: WheelView.side))
    private var panel: NSPanel?
    private var urls: [URL] = []
    private(set) var mode = WheelMode.convert
    private var closing = false
    private var clickMonitors: [Any] = []

    init(model: AppModel, runner: QuickRunner, actions: FileActionRunner) {
        self.model = model
        self.runner = runner
        self.actions = actions
        view.close = { [weak self] in self?.close() }
    }

    var isOpen: Bool { panel?.isVisible == true && !closing }

    /// The wheel itself, for checks.
    var wheelView: WheelView { view }

    func show(for urls: [URL], mode: WheelMode = .convert, at point: CGPoint = NSEvent.mouseLocation) {
        // Tapping the key again leaves the wheel as it is. The other key swaps wheels in place.
        if isOpen && urls == self.urls && mode == self.mode { return }
        self.urls = urls
        self.mode = mode
        let (slices, heading) = mode == .convert ? content(for: urls) : actionContent(for: urls)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        Sounds.shared.prepare()
        view.show(slices, heading: heading, urls: urls,
                  label: mode == .convert ? "File type wheel" : "File actions wheel", centre: openChoice)

        let appearing = !isOpen
        if appearing {
            Feedback.play(.wheelOpen)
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
        closing = false
        panel.ignoresMouseEvents = false
        if appearing { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(view)
        if appearing {
            grow(panel)
            watchClicks()
        }
    }

    func close() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        view.stopAnimating()
        guard let panel, panel.isVisible, !closing else { return }
        closing = true
        // Clicks go straight through while it fades.
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // It may have been opened again while fading.
                guard let self, self.closing else { return }
                self.panel?.orderOut(nil)
                self.closing = false
            }
        })
    }

    /// Fades in and springs up to size.
    private func grow(_ panel: NSPanel) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            panel.animator().alphaValue = 1
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let glass = panel.contentView?.subviews.first else { return }
        glass.wantsLayer = true
        let middle = glass.bounds.width / 2
        var small = CATransform3DMakeTranslation(middle, middle, 0)
        small = CATransform3DScale(small, 0.78, 0.78, 1)
        small = CATransform3DTranslate(small, -middle, -middle, 0)
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = small
        spring.toValue = CATransform3DIdentity
        spring.stiffness = 320
        spring.damping = 21
        spring.duration = spring.settlingDuration
        glass.layer?.add(spring, forKey: "grow")
    }

    // MARK: - Clicking away

    /// A click anywhere outside the wheel puts it away, whichever app it lands in.
    private func watchClicks() {
        guard clickMonitors.isEmpty else { return }
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Other apps and the desktop.
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: buttons) { [weak self] _ in
            MainActor.assumeIsolated { self?.clicked(at: NSEvent.mouseLocation) }
        }
        // Converter's own windows.
        let here = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak self] event in
            MainActor.assumeIsolated { self?.clicked(at: NSEvent.mouseLocation) }
            return event
        }
        clickMonitors = [elsewhere, here].compactMap { $0 }
    }

    /// Closes the wheel if a point on screen is outside its round shape.
    func clicked(at point: CGPoint) {
        guard isOpen, let frame = panel?.frame else { return }
        if hypot(point.x - frame.midX, point.y - frame.midY) > WheelView.side / 2 { close() }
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

    /// "Open app", in the middle of both wheels.
    var openChoice: WheelSlice {
        WheelSlice(title: "Open app", symbol: "arrow.up.forward.app") { [weak self] urls in
            self?.openApp(urls)
        }
    }

    /// The file types these files can become, and a few words about what is being dragged.
    func content(for urls: [URL]) -> ([WheelSlice], String) {
        guard let batches = try? Engine.batches(for: urls) else { return ([], "Can't convert these") }
        guard batches.count == 1, let batch = batches.first else { return ([], "Mixed files") }

        let suggested = Engine.suggestedFormat(for: batch)?.id
        let picks = model.settings.wheelTypes[batch.kind]
        let slices = Engine.wheelChoices(for: batch, picks: picks).map { goal in
            var choice = slice(goal, batch)
            choice.isSuggested = goal.id == suggested
            return choice
        }
        return (slices, batch.kind.title(count: batch.urls.count).capitalizedFirst)
    }

    /// AirDrop, Cut, Copy, Move, Copy Path and Terminal. They work on anything.
    func actionContent(for urls: [URL]) -> ([WheelSlice], String) {
        let slices = FileAction.allCases.map { action in
            WheelSlice(title: action.title, symbol: action.symbol, detail: action.detail) { [weak self] dropped in
                self?.actions.perform(action, on: dropped)
            }
        }
        let heading = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items"
        return (slices, heading)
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
