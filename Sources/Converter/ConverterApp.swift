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
    private lazy var fileActions = FileActionRunner(model: model, runner: runner)
    private lazy var wheel = WheelController(model: model, runner: runner, actions: fileActions)
    private let dragWatcher = DragWatcher()
    private let folderWatcher = FolderWatcher()
    private var folderTimer: Timer?
    private var statusItem: StatusItem?
    private var subscriptions: Set<AnyCancellable> = []

    override init() {
        Theme.useBlueControls()
        super.init()
        model.showWindow = { [weak self] in self?.showWindow() }
        model.fileAction = { [weak self] action, urls in self?.fileActions.perform(action, on: urls) }
        let settings = model.settings
        Sounds.shared.isOn = { settings.soundsOn }
        Sounds.shared.setting = { settings.sound($0) }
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

        dragWatcher.keys = { [weak self] in
            guard let settings = self?.model.settings else { return [:] }
            var keys: [WheelMode: WheelKey] = [:]
            if settings.wheelEnabled { keys[.convert] = settings.wheelKey }
            if settings.actionsEnabled { keys[.actions] = settings.actionsKey }
            return keys
        }
        dragWatcher.onKey = { [weak self] mode, urls in self?.wheel.show(for: urls, mode: mode) }
        dragWatcher.onEscape = { [weak self] in self?.wheel.close() }

        model.settings.$menuBarIcon
            .sink { [weak self] shown in self?.statusItem?.isShown = shown }
            .store(in: &subscriptions)
        model.settings.$cutShortcut
            .sink { [weak self] on in self?.fileActions.cutShortcut = on }
            .store(in: &subscriptions)
        model.settings.$wheelEnabled.combineLatest(model.settings.$actionsEnabled)
            .sink { [weak self] convert, actions in
                guard let self else { return }
                if convert || actions {
                    dragWatcher.start()
                } else {
                    dragWatcher.stop()
                }
                // A wheel that was just switched off goes away.
                if (wheel.mode == .convert && !convert) || (wheel.mode == .actions && !actions) {
                    wheel.close()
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
            mainWindow = makeWindow("Converter", view, size: NSSize(width: 640, height: 720),
                                    minSize: NSSize(width: 560, height: 600))
        }
        present(mainWindow)
    }

    func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: model.settings)
                .environmentObject(model)
                .glassWindow()
            settingsWindow = makeWindow("Converter Settings", view, size: NSSize(width: 680, height: 560),
                                        minSize: NSSize(width: 620, height: 500))
        }
        present(settingsWindow)
    }

    private func makeWindow<Content: View>(_ title: String, _ view: Content, size: NSSize,
                                           minSize: NSSize) -> NSWindow {
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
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
        window.contentMinSize = minSize
        window.center()
        window.setFrameAutosaveName(title)
        // A size saved by an older version may be too small now.
        let saved = window.contentRect(forFrameRect: window.frame).size
        if saved.width < minSize.width || saved.height < minSize.height {
            window.setContentSize(NSSize(width: max(saved.width, size.width), height: max(saved.height, size.height)))
            window.center()
        }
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

    /// Finder's right-click "Paste Here with Converter". Unlike Finder's own paste, it
    /// also saves copied text or a picture as a file.
    @objc func pasteHere(_ pasteboard: NSPasteboard, userData: String?,
                         error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = DragWatcher.urls(on: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "There was no folder to paste into."
            return
        }
        fileActions.paste(into: urls)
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
