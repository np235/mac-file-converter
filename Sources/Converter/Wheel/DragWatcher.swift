import AppKit

/// Notices "a file is being dragged and a wheel key was just tapped".
///
/// It only looks at which mouse button and modifier keys are down, and at the
/// drag clipboard, so macOS asks for no extra permission.
@MainActor
final class DragWatcher {
    /// The key for each wheel, or nil while that wheel is switched off.
    var keys: () -> [WheelMode: WheelKey] = { [.convert: .shift, .actions: .command] }
    var onKey: (WheelMode, [URL]) -> Void = { _, _ in }
    var onEscape: () -> Void = {}

    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var restingCount = 0
    private var wasDown = false
    private var previous: CGEventFlags = []
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = NSPasteboard(name: .drag)) {
        self.pasteboard = pasteboard
        restingCount = pasteboard.changeCount
    }

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        restingCount = pasteboard.changeCount
        // Stops macOS slowing the app down while it waits in the background.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching for the file wheel")
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func tick() {
        handle(mouseDown: NSEvent.pressedMouseButtons & 1 != 0,
               flags: CGEventSource.flagsState(.combinedSessionState),
               // Asking about ordinary keys needs permission, so Escape is only
               // checked if that has already been given.
               escape: CGPreflightListenEventAccess()
                   && CGEventSource.keyState(.combinedSessionState, key: 53))
    }

    /// One look at the mouse and keyboard.
    func handle(mouseDown: Bool, flags: CGEventFlags, escape: Bool) {
        defer { previous = flags }

        if escape { onEscape() }

        guard mouseDown else {
            // Notes the count once, as the button comes up.
            if wasDown { restingCount = pasteboard.changeCount }
            wasDown = false
            return
        }
        wasDown = true
        // The drag clipboard changes when something starts being dragged.
        guard pasteboard.changeCount != restingCount else { return }
        // Only the moment the key goes down counts, so a key held from before is ignored.
        let keys = keys()
        // The file type wheel wins if both keys go down at once.
        guard let mode = [WheelMode.convert, .actions].first(where: { mode in
            guard let flag = keys[mode]?.flag else { return false }
            return flags.contains(flag) && !previous.contains(flag)
        }) else { return }
        let urls = Self.urls(on: pasteboard)
        if !urls.isEmpty { onKey(mode, urls) }
    }

    static func urls(on pasteboard: NSPasteboard) -> [URL] {
        let found = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        return found.compactMap { url in
            if url.isFileURL {
                // Finder can hand over an ID instead of a path.
                return (url as NSURL).filePathURL ?? url
            }
            return ["http", "https"].contains(url.scheme?.lowercased() ?? "") ? url : nil
        }
    }
}
