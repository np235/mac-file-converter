import AppKit
import ApplicationServices
import ConverterEngine

/// Cut and paste for Finder, which has no Cut of its own.
///
/// ⌘X (if switched on): Finder is sent ⌘C instead, and what it copies is marked as cut.
///
/// While a cut is waiting: shows the strip that says so, and makes Finder's own paste
/// move the files. Finder can move with ⌥⌘V, or "Move Item Here" hiding behind "Paste
/// Item" in its menus, and Converter picks that for you. Finder does the move, so its
/// Undo (⌘Z) works.
///
/// Needs Accessibility access. Clicks are only looked at while a cut is waiting, and keys
/// too unless ⌘X is switched on.
@MainActor
final class CutKeys {
    /// Whether ⌘X in Finder cuts the selected files.
    var cutShortcut = false { didSet { refresh() } }
    /// Called with what ⌘X picked up.
    var cutSelected: (([URL]) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// What the tap was set up to look at.
    private var watching: CGEventMask = 0
    /// A cut has been made and not pasted yet.
    private var waiting = false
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
        banner.hide()
        self.files = files
        self.board = board
        waiting = true
        shownAllowed = nil
        refresh()
    }

    /// Forgets about the waiting cut, and takes the strip away.
    func stop() {
        waiting = false
        banner.hide()
        refresh()
    }

    private func cancel() {
        if Clipboard.hasCut(on: board) { board.clearContents() }
        stop()
    }

    /// Starts or stops looking, to match what there is to do.
    private func refresh() {
        guard waiting || cutShortcut else {
            timer?.invalidate()
            timer = nil
            return unhook()
        }
        if timer == nil {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        check()
    }

    private func unhook() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        clicked = nil
        pressed = nil
    }

    private var what: String {
        files.count == 1 ? "“\(files[0].lastPathComponent)”" : "\(files.count) items"
    }

    private func check() {
        if waiting {
            // Something else was copied, so the cut is forgotten.
            if !Clipboard.hasCut(on: board) {
                waiting = false
                banner.forgotten()
                return refresh()
            }
            // They have all been moved, so the cut is used up and the old places are no use.
            if files.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) {
                board.clearContents()
                waiting = false
                banner.moved(what)
                return refresh()
            }
            // Also picks up access that was allowed after the cut.
            let allowed = Self.isAllowed
            if allowed != shownAllowed {
                shownAllowed = allowed
                banner.waiting(what, allowed: allowed)
            }
        }
        listen()
    }

    private func listen() {
        // A tap left behind after access is taken away can freeze the keyboard.
        guard Self.isAllowed else { return unhook() }
        // Either button can choose a menu entry, so a waiting cut watches both.
        let types: [CGEventType] = waiting
            ? [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp] : [.keyDown]
        let wanted = types.reduce(0) { $0 | CGEventMask(1 << $1.rawValue) }
        guard tap == nil || watching != wanted else { return }
        unhook()
        let callback: CGEventTapCallBack = { _, type, event, info in
            var swallow = false
            if let info {
                let keys = Unmanaged<CutKeys>.fromOpaque(info).takeUnretainedValue()
                swallow = MainActor.assumeIsolated { keys.handle(type, event) }
            }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: wanted, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        watching = wanted
    }

    /// - Returns: true to keep the event from Finder.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // macOS switches a slow tap off. Switch it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, Self.isAllowed { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // The button coming up after a "Paste Item" that was held back.
        if (type == .leftMouseUp || type == .rightMouseUp), let item = clicked {
            clicked = nil
            paste(item)
            return true
        }
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == "com.apple.finder" else { return false }
        if type == .keyDown, cutShortcut,
           Clipboard.isPlainCut(NSEvent(cgEvent: event)?.charactersIgnoringModifiers, event.flags),
           !isTyping(in: front) {
            // Holding the keys down repeats. Once is enough.
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { copyThenCut() }
            return true
        }
        guard waiting, Clipboard.hasCut(on: board) else { return false }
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

    /// Sends Finder ⌘C, then marks what it copied as cut. With nothing selected Finder
    /// copies nothing, and the clipboard stays as it was. (Rewriting the ⌘X event into
    /// ⌘C did not work: Finder ignored it.)
    private func copyThenCut() {
        let general = NSPasteboard.general
        let before = general.changeCount
        let keyboard = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            // 8 is the C key.
            let key = CGEvent(keyboardEventSource: keyboard, virtualKey: 8, keyDown: down)
            key?.flags = .maskCommand
            key?.post(tap: .cgSessionEventTap)
        }
        Task { [weak self] in
            for _ in 0..<100 {
                try? await Task.sleep(nanoseconds: 20_000_000)
                if general.changeCount != before, case .files(let files, _) = Clipboard.content(of: general) {
                    self?.cutSelected?(files)
                    return
                }
            }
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

    /// Typing a new name or a search: ⌘X and ⌘V should work on words, as usual. That
    /// includes a box floating over Finder, such as Spotlight.
    private func isTyping(in app: NSRunningApplication) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        var owner: pid_t = 0
        if let focused = value(kAXFocusedApplicationAttribute, of: system), CFGetTypeID(focused) == AXUIElementGetTypeID(),
           AXUIElementGetPid(focused as! AXUIElement, &owner) == .success, owner != app.processIdentifier {
            return true
        }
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
