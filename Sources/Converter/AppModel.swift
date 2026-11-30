import AppKit
import ConverterEngine
import SwiftUI

/// Which screen is showing, and the actions that move between them.
@MainActor
final class AppModel: ObservableObject {

    enum Screen: Equatable {
        case drop
        case choose(Batch)
        case working(current: Int, total: Int)
        case done([FileResult], stopped: Bool)
    }

    @Published var screen: Screen = .drop
    @Published var errorMessage: String?
    @Published private(set) var isStopping = false

    private var job: Task<Void, Never>?

    var isBusy: Bool {
        if case .working = screen { return true }
        return false
    }

    /// Called for dropped, chosen and pasted items.
    @discardableResult
    func open(_ urls: [URL]) -> Bool {
        guard !isBusy else { return false }
        do {
            screen = .choose(try Engine.batch(for: urls))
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
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = Engine.openableTypes
        panel.prompt = "Choose"
        if panel.runModal() == .OK {
            open(panel.urls)
        }
    }

    func run(_ goal: Goal, on batch: Batch) {
        guard !isBusy else { return }
        let total = batch.urls.count
        screen = .working(current: 0, total: total)
        errorMessage = nil
        isStopping = false
        job = Task {
            let results = await Engine.run(goal, on: batch) { index in
                self.screen = .working(current: index, total: total)
            }
            // Stopped before anything finished: go back to the buttons.
            screen = results.isEmpty
                ? .choose(batch)
                : .done(results, stopped: results.count < total)
        }
    }

    /// Stops after the current photo. Files already saved are kept.
    func stop() {
        isStopping = true
        job?.cancel()
    }

    func startOver() {
        screen = .drop
        errorMessage = nil
    }

    func showInFolder(_ results: [FileResult]) {
        let saved = results.compactMap { result -> URL? in
            if case .saved(let url) = result.outcome { return url }
            return nil
        }
        NSWorkspace.shared.activateFileViewerSelecting(saved)
    }
}
