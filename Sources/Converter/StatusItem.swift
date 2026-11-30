import AppKit

/// The menu bar icon. Click to open the window, right-click for a menu,
/// or drop files on it.
@MainActor
final class StatusItem {
    struct Actions {
        var open: () -> Void
        var drop: ([URL]) -> Void
        var chooseFiles: () -> Void
        var clipboard: () -> Void
        var history: () -> Void
        var settings: () -> Void
    }

    private var item: NSStatusItem?
    private let actions: Actions

    init(actions: Actions) {
        self.actions = actions
    }

    var isShown: Bool {
        get { item != nil }
        set {
            if newValue == isShown { return }
            if newValue {
                add()
            } else if let item {
                NSStatusBar.system.removeStatusItem(item)
                self.item = nil
            }
        }
    }

    private func add() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = item.button else { return }
        let image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath",
                            accessibilityDescription: "Converter")
        image?.isTemplate = true
        button.image = image
        button.toolTip = "Converter: click to open, or drop files here"

        let catcher = DropCatcher(frame: button.bounds)
        catcher.autoresizingMask = [.width, .height]
        catcher.onClick = actions.open
        catcher.onDrop = actions.drop
        catcher.menuProvider = { [weak self] in self?.menu() ?? NSMenu() }
        catcher.setAccessibilityElement(true)
        catcher.setAccessibilityRole(.button)
        catcher.setAccessibilityLabel("Converter")
        button.addSubview(catcher)
        self.item = item
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) {
            menu.addItem(ActionItem(title, action))
        }
        add("Open Converter", actions.open)
        add("Choose Files…", actions.chooseFiles)
        add("Convert What's Copied", actions.clipboard)
        add("Recent", actions.history)
        menu.addItem(.separator())
        add("Settings…", actions.settings)
        add("Quit Converter") { NSApp.terminate(nil) }
        return menu
    }
}

private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(perform_), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func perform_() { run() }
}

private final class DropCatcher: NSView {
    var onClick: () -> Void = {}
    var onDrop: ([URL]) -> Void = { _ in }
    var menuProvider: () -> NSMenu = { NSMenu() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .URL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { showMenu(event) } else { onClick() }
    }

    override func rightMouseDown(with event: NSEvent) { showMenu(event) }

    private func showMenu(_ event: NSEvent) {
        menuProvider().popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 5), in: self)
    }

    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.4).cgColor
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { layer?.backgroundColor = nil }
    override func draggingEnded(_ sender: NSDraggingInfo) { layer?.backgroundColor = nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = DragWatcher.urls(on: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        DispatchQueue.main.async { self.onDrop(urls) }
        return true
    }
}
