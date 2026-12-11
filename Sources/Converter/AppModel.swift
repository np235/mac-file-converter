import AppKit
import ConverterEngine
import SwiftUI

/// A finished (or stopped) piece of work, kept so it can be retried or undone.
struct Report: Equatable {
    var results: [FileResult]
    let batch: Batch
    let goal: Goal?
    let options: RunOptions
    var stopped = false
    var isRename = false
    /// What Undo reverses.
    var entry: HistoryEntry?
    /// A recipe turned several files into one.
    var combined = false

    /// The files to ask "keep or delete?" about.
    var originals: [URL] {
        if isRename { return [] }
        return Engine.originals(replacedBy: results, batch: batch,
                                combined: combined || goal?.operation.combinesAll == true)
    }

    static func == (a: Report, b: Report) -> Bool { a.results == b.results && a.stopped == b.stopped }
}

/// Which screen is showing, and the actions that move between them.
@MainActor
final class AppModel: ObservableObject {

    enum Screen: Equatable {
        case drop
        /// More than one kind of file was dropped.
        case pick([Batch])
        case choose(Batch)
        /// A button needs a page range, size limit or password first.
        case ask(Batch, Goal)
        case working(current: Int, total: Int)
        case done(Report)
        case editor(Batch, Goal)
        case rename(Batch)
        case history
    }

    @Published var screen: Screen = .drop
    @Published var errorMessage: String?
    @Published private(set) var isStopping = false

    let settings = AppSettings()
    let history: History = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Converter", isDirectory: true)
        return History(file: folder.appendingPathComponent("history.json"))
    }()
    /// Brings the main window forward.
    var showWindow: () -> Void = {}
    /// One of the file actions, such as AirDrop or Paste.
    var fileAction: (FileAction, [URL]) -> Void = { _, _ in }

    private var job: Task<Void, Never>?

    var isBusy: Bool {
        if case .working = screen { return true }
        return false
    }

    // MARK: - Opening

    /// Called for dropped, chosen and pasted items.
    @discardableResult
    func open(_ urls: [URL]) -> Bool {
        guard !isBusy else { return false }
        do {
            let batches = try Engine.batches(for: urls)
            screen = batches.count == 1 ? .choose(batches[0]) : .pick(batches)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func openWebAddress(_ text: String) {
        do {
            open([try Engine.webAddress(from: text)])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func chooseFiles() {
        showWindow()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = Engine.openableTypes + [.folder]
        panel.prompt = "Choose"
        if panel.runModal() == .OK {
            open(panel.urls)
        }
    }

    /// Opens whatever was copied: files, a web address, or a picture.
    func openClipboard() {
        showWindow()
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            open(urls)
        } else if let text = pasteboard.string(forType: .string),
                  text.lowercased().hasPrefix("http"), let url = try? Engine.webAddress(from: text) {
            open([url])
        } else if let image = NSImage(pasteboard: pasteboard),
                  let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            let folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            let stamp = DateFormatter()
            stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let file = folder.appendingPathComponent("Clipboard \(stamp.string(from: Date())).png")
            do {
                try png.write(to: file, options: .withoutOverwriting)
                open([file])
            } catch {
                errorMessage = "The copied picture couldn't be saved to your Pictures folder."
            }
        } else {
            errorMessage = "There's nothing on the clipboard I can convert. Copy a file, picture or web link first."
        }
    }

    // MARK: - Running

    /// A button was pressed.
    func select(_ goal: Goal, on batch: Batch) {
        errorMessage = nil
        switch goal.interaction {
        case .none: run(goal, on: batch)
        case .rename: screen = .rename(batch)
        case .redact, .crop: screen = .editor(batch, goal)
        case .pageRange, .targetSize: screen = .ask(batch, goal)
        }
    }

    func run(_ goal: Goal, on batch: Batch, options: RunOptions = RunOptions()) {
        start(total: goal.operation.combinesAll ? 1 : batch.urls.count, batch: batch) { progress in
            let results = await Engine.run(goal, on: batch, options: options, progress: progress)
            return (results, Report(results: results, batch: batch, goal: goal, options: options), goal.title)
        }
    }

    func run(_ recipe: Recipe, on batch: Batch) {
        start(total: recipe.steps.count, batch: batch) { progress in
            let results = await Engine.run(recipe, on: batch, progress: progress)
            let report = Report(results: results, batch: batch, goal: nil, options: RunOptions(),
                                combined: Engine.combinesFiles(recipe))
            return (results, report, recipe.name)
        }
    }

    private func start(total: Int, batch: Batch,
                       work: @escaping @MainActor (@escaping (Int) -> Void) async -> ([FileResult], Report, String)) {
        guard !isBusy else { return }
        screen = .working(current: 0, total: total)
        errorMessage = nil
        isStopping = false
        job = Task {
            var (results, report, title) = await work { index in
                self.screen = .working(current: index, total: total)
            }
            report.entry = history.record(title, results: results)
            report.stopped = Task.isCancelled
            // Stopped before anything finished: go back to the buttons.
            screen = results.isEmpty ? .choose(batch) : .done(report)
            if results.contains(where: { !$0.savedFiles.isEmpty }) { Feedback.play(.done) }
        }
    }

    /// Tries the locked files again with a password.
    func retry(_ report: Report, password: String) {
        guard let goal = report.goal else { return }
        let locked = report.results.filter {
            if case .needsPassword = $0.outcome { return true } else { return false }
        }.map(\.input)
        // Joining needs every file again.
        let urls = goal.operation.combinesAll ? report.batch.urls : locked
        var options = report.options
        options.password = password
        run(goal, on: Batch(kind: report.batch.kind, urls: urls), options: options)
    }

    /// Stops after the current photo. Files already saved are kept.
    func stop() {
        isStopping = true
        job?.cancel()
    }

    func rename(_ suggestions: [NameSuggestion], batch: Batch) {
        let results = Renamer.apply(suggestions)
        let entry = history.record("Rename", results: results, isRename: true)
        screen = .done(Report(results: results, batch: batch, goal: nil, options: RunOptions(),
                              isRename: true, entry: entry))
    }

    func finishEditing(_ result: FileResult, batch: Batch, goal: Goal) {
        let entry = history.record(goal.title, results: [result])
        screen = .done(Report(results: [result], batch: batch, goal: nil, options: RunOptions(),
                              entry: entry))
    }

    // MARK: - Moving around

    func startOver() {
        guard !isBusy else { return }
        screen = .drop
        errorMessage = nil
    }

    /// The same files again, for choosing something else. Ones that are gone are
    /// left out, and nil means none are left.
    func stillThere(_ batch: Batch) -> Batch? {
        let urls = batch.urls.filter { !$0.isFileURL || FileManager.default.fileExists(atPath: $0.path) }
        return urls.isEmpty ? nil : Batch(kind: batch.kind, urls: urls)
    }

    func goBack(to batch: Batch) {
        guard !isBusy, let batch = stillThere(batch) else { return }
        screen = .choose(batch)
        errorMessage = nil
    }

    func showHistory() {
        guard !isBusy else { return }
        showWindow()
        screen = .history
        errorMessage = nil
    }

    func reveal(_ urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.isEmpty {
            errorMessage = "Those files have been moved or deleted."
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(existing)
        }
    }

    /// Files on the screen were moved, so it follows them.
    func filesMoved(_ moves: [(from: URL, to: URL)]) {
        guard case .choose(let batch) = screen, !moves.isEmpty else { return }
        let urls = batch.urls.map { url in moves.first { $0.from == url }?.to ?? url }
        screen = .choose(Batch(kind: batch.kind, urls: urls))
    }

    func undo(_ entry: HistoryEntry) {
        errorMessage = history.undo(entry)
    }

    /// The user chose to delete originals. They go to the Trash.
    @discardableResult
    func deleteOriginals(_ originals: [URL], for entry: HistoryEntry?) -> Bool {
        errorMessage = history.bin(originals, for: entry)
        return errorMessage == nil
    }
}
