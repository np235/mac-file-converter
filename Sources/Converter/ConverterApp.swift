import AppKit
import Combine
import ConverterEngine
import SwiftUI

@main
struct ConverterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Windows are opened by the app delegate, so the menu bar icon,
        // wheel and Finder can open them too.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { appDelegate.showSettings() }
                        .keyboardShortcut(",")
                }
                CommandMenu("Convert") {
                    Button("Open…") { appDelegate.model.chooseFiles() }
                        .keyboardShortcut("o")
                    Button("Convert What's Copied") { appDelegate.model.openClipboard() }
                        .keyboardShortcut("v", modifiers: [.command, .shift])
                    Button("Recent") { appDelegate.model.showHistory() }
                        .keyboardShortcut("y")
                    Divider()
                    Button("Show Window") { appDelegate.showWindow() }
                        .keyboardShortcut("0")
                    Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                        .keyboardShortcut("w")
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private lazy var runner = QuickRunner(model: model)
    private lazy var wheel = WheelController(model: model, runner: runner)
    private let dragWatcher = DragWatcher()
    private let folderWatcher = FolderWatcher()
    private var folderTimer: Timer?
    private var statusItem: StatusItem?
    private var subscriptions: Set<AnyCancellable> = []

    override init() {
        Theme.useBlueControls()
        super.init()
        model.showWindow = { [weak self] in self?.showWindow() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItem(actions: .init(
            open: { [weak self] in self?.showWindow() },
            drop: { [weak self] urls in
                self?.showWindow()
                self?.model.open(urls)
            },
            chooseFiles: { [weak self] in self?.model.chooseFiles() },
            clipboard: { [weak self] in self?.model.openClipboard() },
            history: { [weak self] in self?.model.showHistory() },
            settings: { [weak self] in self?.showSettings() }))

        dragWatcher.key = { [weak self] in self?.model.settings.wheelKey ?? .shift }
        dragWatcher.onKey = { [weak self] urls in self?.wheel.show(for: urls) }
        dragWatcher.onEscape = { [weak self] in self?.wheel.close() }

        model.settings.$menuBarIcon
            .sink { [weak self] shown in self?.statusItem?.isShown = shown }
            .store(in: &subscriptions)
        model.settings.$wheelEnabled
            .sink { [weak self] on in
                if on {
                    self?.dragWatcher.start()
                } else {
                    self?.dragWatcher.stop()
                    self?.wheel.close()
                }
            }
            .store(in: &subscriptions)

        folderTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkFolders() }
        }

        // Finder's right-click "Convert with Converter".
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()

        showWindow()
    }

    private func checkFolders() {
        let rules = model.settings.watchRules
        guard !rules.isEmpty else { return }
        let recipes = model.settings.recipes
        Task {
            for (rule, results) in await folderWatcher.check(rules, recipes: recipes) {
                let saved = results.flatMap(\.savedFiles)
                let entry = model.history.record("Watched folder", results: results)
                runner.report(title: rule.folder.lastPathComponent, results: results, saved: saved,
                              entry: entry, originals: Engine.originals(replacedBy: results))
            }
        }
    }

    // MARK: - Windows

    func showWindow() {
        if mainWindow == nil {
            let view = ContentView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .frame(minWidth: 560, minHeight: 600)
                .glassWindow()
            mainWindow = makeWindow("Converter", view, size: NSSize(width: 640, height: 720), resizable: true)
        }
        present(mainWindow)
    }

    func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: model.settings)
                .environmentObject(model)
                .glassWindow()
            settingsWindow = makeWindow("Converter Settings", view, size: NSSize(width: 600, height: 480),
                                        resizable: false)
        }
        present(settingsWindow)
    }

    private func makeWindow<Content: View>(_ title: String, _ view: Content, size: NSSize,
                                           resizable: Bool) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style,
                              backing: .buffered, defer: false)
        window.title = title
        // Lets the desktop show through, title bar included.
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        // An empty toolbar gives the rounder corners of current Mac windows.
        if #available(macOS 26.0, *) {
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
        }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.setContentSize(size)
        if resizable { window.contentMinSize = NSSize(width: 560, height: 600) }
        window.center()
        window.setFrameAutosaveName(title)
        return window
    }

    private func present(_ window: NSWindow?) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - From outside

    /// Files dropped on the Dock icon, or opened with "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        showWindow()
        model.open(urls)
    }

    /// The Finder right-click menu item.
    @objc func convertFiles(_ pasteboard: NSPasteboard, userData: String?,
                            error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = DragWatcher.urls(on: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "There were no files to convert."
            return
        }
        showWindow()
        model.open(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    // With the menu bar icon on, the wheel keeps working after the window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !model.settings.menuBarIcon
    }
}
