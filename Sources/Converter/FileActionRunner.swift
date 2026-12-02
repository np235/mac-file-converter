import AppKit
import ConverterEngine

/// Does the file actions: AirDrop, Copy, Move, Copy Path and Terminal.
/// They work on anything dragged: folders, mixed files, files that can't be converted.
@MainActor
final class FileActionRunner: NSObject, NSSharingServiceDelegate {
    private let model: AppModel
    private let runner: QuickRunner
    private var sharing: NSSharingService?
    /// Where Copy and Copy Path put things. Checks use a private one.
    var pasteboard = NSPasteboard.general

    init(model: AppModel, runner: QuickRunner) {
        self.model = model
        self.runner = runner
    }

    func perform(_ action: FileAction, on urls: [URL]) {
        let files = urls.filter { !$0.isFileURL || FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else {
            runner.say(action.title, "Those files have been moved or deleted.")
            return
        }
        switch action {
        case .airDrop: airDrop(files)
        case .copy: copy(files)
        case .move: chooseFolder(for: files)
        case .copyPath: copyPaths(files)
        case .terminal: openTerminal(files)
        }
    }

    private func describe(_ urls: [URL]) -> String {
        if urls.count == 1 { return "“\(urls[0].lastPathComponent)”" }
        return "\(urls.count) items"
    }

    // MARK: - AirDrop

    private func airDrop(_ urls: [URL]) {
        let items = urls.filter(\.isFileURL)
        guard let service = NSSharingService(named: .sendViaAirDrop), !items.isEmpty,
              service.canPerform(withItems: items) else {
            runner.say("AirDrop isn't available", "Check that Wi-Fi and Bluetooth are on, then try again.")
            return
        }
        // The picker needs Converter in front.
        NSApp.activate(ignoringOtherApps: true)
        service.delegate = self
        sharing = service
        service.perform(withItems: items)
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any],
                                    error: Error) {
        let cancelled = (error as NSError).code == NSUserCancelledError
        Task { @MainActor in
            if !cancelled { self.runner.say("AirDrop didn't finish", error.localizedDescription) }
            self.sharing = nil
        }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        Task { @MainActor in self.sharing = nil }
    }

    // MARK: - Clipboard

    private func copy(_ urls: [URL]) {
        let board = pasteboard
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        runner.say("Copied \(describe(urls))", "Paste in Finder with ⌘V.")
    }

    private func copyPaths(_ urls: [URL]) {
        let board = pasteboard
        board.clearContents()
        board.setString(FileActions.pathText(urls), forType: .string)
        runner.say(urls.count == 1 ? "Copied the path" : "Copied \(urls.count) paths",
                   urls.count == 1 ? urls[0].path : "One path per line.")
    }

    // MARK: - Terminal

    private func openTerminal(_ urls: [URL]) {
        guard let folder = FileActions.terminalFolder(for: urls) else {
            runner.say("Nothing to open", "Web addresses don't have a folder.")
            return
        }
        var app = model.settings.terminal
        if !app.isInstalled { app = .terminal }
        guard let appURL = app.appURL else {
            runner.say("Terminal is missing", "Converter couldn't find the Terminal app.")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([folder], withApplicationAt: appURL, configuration: configuration) { _, error in
            guard let error else { return }
            Task { @MainActor in self.runner.say("\(app.title) didn't open", error.localizedDescription) }
        }
    }

    // MARK: - Move

    private static let lastFolderKey = "lastMoveFolder"

    private func chooseFolder(for urls: [URL]) {
        let items = urls.filter(\.isFileURL)
        guard !items.isEmpty else {
            runner.say("Nothing to move", "Web addresses can't be moved.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Move Here"
        panel.message = "Choose where to move \(describe(items)). Nothing there will be replaced."
        if let last = UserDefaults.standard.url(forKey: Self.lastFolderKey) {
            panel.directoryURL = last
        }
        panel.level = .modalPanel
        panel.begin { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            UserDefaults.standard.set(folder, forKey: Self.lastFolderKey)
            Task { @MainActor in await self?.move(items, to: folder) }
        }
    }

    func move(_ urls: [URL], to folder: URL) async {
        runner.say("Moving \(describe(urls))…", "To \(folder.lastPathComponent)")
        // Moving to another disk copies, which can take a while.
        let results = await Task.detached { FileActions.move(urls, to: folder) }.value
        let moved = results.filter { !$0.savedFiles.isEmpty }
        let entry = model.history.record("Move to \(folder.lastPathComponent)", results: results, isRename: true)
        model.filesMoved(moved.map { ($0.input, $0.savedFiles[0]) })
        let summary = moved.isEmpty ? nil
            : "\(moved.count == 1 ? moved[0].savedFiles[0].lastPathComponent : "\(moved.count) items") now in \(folder.lastPathComponent)"
        runner.report(title: "Move", results: results, saved: moved.flatMap(\.savedFiles), entry: entry,
                      summary: summary)
    }
}
