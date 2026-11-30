import AppKit

/// The menu bar icon. Click to open the window, right-click for a menu,
/// or drop files on it.
@MainActor
final class StatusItem: NSObject {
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
        super.init()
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

        // The button handles clicks itself, which works on every macOS version.
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        // A see-through layer on top accepts dropped files. Clicks pass through to the button.
        let catcher = DropCatcher(frame: button.bounds)
        catcher.autoresizingMask = [.width, .height]
        catcher.onDrop = actions.drop
        button.addSubview(catcher)
        self.item = item
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        guard wantsMenu, let item, let button = item.button else {
            actions.open()
            return
        }
        menu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 5), in: button)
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
    var onDrop: ([URL]) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .URL])
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // Unhandled clicks travel up to the button underneath.

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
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
