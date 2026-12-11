import AppKit
import ApplicationServices
import ConverterEngine

/// Looks after a cut until it is pasted: shows the strip that says so, and makes
/// Finder's own paste move the files. Finder has no Cut, but it can move: ⌥⌘V, or
/// "Move Item Here" hiding behind "Paste Item" in its menus. While a cut is waiting
/// Converter picks that for you. Finder does the move, so its Undo (⌘Z) works.
///
/// Needs Accessibility access. Keys and clicks are only looked at while a cut is waiting.
@MainActor
final class CutKeys {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var files: [URL] = []
    private var board = NSPasteboard.general
    private let banner = CutBanner()
    /// Whether the strip was last shown with access allowed.
    private var shownAllowed: Bool?
    /// The "Paste Item" being clicked, held back until the button comes up.
    private var clicked: AXUIElement?
    /// Where a mouse button last went down, to spot press, drag and let go.
    private var pressed: CGPoint?

    init() {
        banner.cancel = { [weak self] in self?.cancel() }
    }

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// What System Settings calls the list, under Privacy & Security. macOS 27 renamed it.
    static var settingsName: String {
        if #available(macOS 27.0, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    /// Lists Converter under Accessibility, ready to be switched on, and opens that page.
    static func askToBeAllowed() {
        let ask = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(ask as CFDictionary)
        if let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(pane)
        }
    }

    /// These files have just been cut.
    func watch(_ files: [URL], on board: NSPasteboard) {
        stop()
        self.files = files
        self.board = board
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        check()
    }

    /// Stops looking, and takes the strip away.
    func stop() {
        unhook()
        banner.hide()
    }

    private func cancel() {
        if Clipboard.hasCut(on: board) { board.clearContents() }
        stop()
    }

    private func unhook() {
        timer?.invalidate()
        timer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        clicked = nil
        pressed = nil
        shownAllowed = nil
    }

    private var what: String {
        files.count == 1 ? "“\(files[0].lastPathComponent)”" : "\(files.count) items"
    }

    private func check() {
        // Something else was copied, so the cut is forgotten.
        guard Clipboard.hasCut(on: board) else {
            unhook()
            return banner.forgotten()
        }
        // They have all been moved, so the cut is used up and the old places are no use.
        if files.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) {
            board.clearContents()
            let moved = what
            unhook()
            return banner.moved(moved)
        }
        // Also picks up access that was allowed after the cut.
        let allowed = Self.isAllowed
        if allowed != shownAllowed {
            shownAllowed = allowed
            banner.waiting(what, allowed: allowed)
        }
        start()
    }

    private func start() {
        guard tap == nil, Self.isAllowed else { return }
        let callback: CGEventTapCallBack = { _, type, event, info in
            var swallow = false
            if let info {
                let keys = Unmanaged<CutKeys>.fromOpaque(info).takeUnretainedValue()
                swallow = MainActor.assumeIsolated { keys.handle(type, event) }
            }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        // Either button can choose a menu entry.
        let wanted: [CGEventType] = [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: wanted.reduce(0) { $0 | CGEventMask(1 << $1.rawValue) }, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
    }

    /// - Returns: true to keep the event from Finder.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // macOS switches a slow tap off. Switch it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // The button coming up after a "Paste Item" that was held back.
        if (type == .leftMouseUp || type == .rightMouseUp), let item = clicked {
            clicked = nil
            paste(item)
            return true
        }
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == "com.apple.finder", Clipboard.hasCut(on: board) else { return false }
        switch type {
        case .keyDown:
            if Clipboard.isPlainPaste(NSEvent(cgEvent: event)?.charactersIgnoringModifiers, event.flags),
               !isTyping(in: front) {
                event.flags.insert(.maskAlternate)
            }
            return false
        case .leftMouseDown, .rightMouseDown:
            pressed = event.location
            guard let item = pasteItem(under: event, in: front) else { return false }
            clicked = item
            return true
        case .leftMouseUp, .rightMouseUp:
            // Pressed somewhere else, dragged onto "Paste Item" and let go. A click that
            // only opens the menu doesn't move, so it never counts.
            guard let start = pressed, hypot(event.location.x - start.x, event.location.y - start.y) > 6,
                  let item = pasteItem(under: event, in: front) else { return false }
            pressed = nil
            paste(item)
            return true
        default:
            return false
        }
    }

    /// The "Paste Item" under the pointer, if choosing it should move instead.
    private func pasteItem(under event: CGEvent, in app: NSRunningApplication) -> AXUIElement? {
        // Holding Option already shows Finder's own "Move Item Here".
        guard !event.flags.contains(.maskAlternate), let item = menuItem(at: event.location),
              moveItem(beside: item) != nil, !isTyping(in: app) else { return nil }
        return item
    }

    private func paste(_ item: AXUIElement) {
        // If moving can't be done, do what was clicked.
        if let move = moveItem(beside: item), AXUIElementPerformAction(move, kAXPressAction as CFString) == .success {
            return
        }
        AXUIElementPerformAction(item, kAXPressAction as CFString)
    }

    private func menuItem(at point: CGPoint) -> AXUIElement? {
        let screen = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(screen, 0.2)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(screen, Float(point.x), Float(point.y), &found) == .success,
              let found, value(kAXRoleAttribute, of: found) as? String == kAXMenuItemRole else { return nil }
        return found
    }

    /// For a "Paste Item" entry, the "Move Item Here" entry in the same menu.
    private func moveItem(beside item: AXUIElement) -> AXUIElement? {
        guard let title = value(kAXTitleAttribute, of: item) as? String,
              let wanted = Clipboard.moveTitle(forPaste: title),
              let menu = value(kAXParentAttribute, of: item), CFGetTypeID(menu) == AXUIElementGetTypeID(),
              let entries = value(kAXChildrenAttribute, of: menu as! AXUIElement) as? [AXUIElement] else { return nil }
        return entries.first { value(kAXTitleAttribute, of: $0) as? String == wanted }
    }

    private func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &result)
        return result
    }

    /// Typing a new name or a search: ⌘V should paste words, as usual.
    private func isTyping(in app: NSRunningApplication) -> Bool {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.2)
        var focus: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focus) == .success,
              let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() else { return false }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(focus as! AXUIElement, kAXRoleAttribute as CFString, &role)
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role as? String ?? "")
    }
}
