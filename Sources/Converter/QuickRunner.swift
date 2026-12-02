import AppKit
import ConverterEngine
import SwiftUI

/// Takes clicks straight away, though the notice never comes to the front.
private final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// What the small corner notice is showing.
@MainActor
final class Notice: ObservableObject {
    @Published var title = ""
    @Published var detail = ""
    @Published var working = false
    @Published var files: [URL] = []
    @Published var canUndo = false
    /// How many originals are waiting for "keep or delete?".
    @Published var asking = 0
}

/// Runs jobs started away from the main window (wheel and watched folders)
/// and reports them in a small notice in the corner of the screen.
@MainActor
final class QuickRunner {
    private let model: AppModel
    private let notice = Notice()
    private var panel: NSPanel?
    private var job: Task<Void, Never>?
    private var hiding: Task<Void, Never>?
    private var queue: [@MainActor () async -> Void] = []
    private var entry: HistoryEntry?
    /// Originals not yet answered for. Later jobs add to the same question.
    private var unanswered: [(originals: [URL], entry: HistoryEntry?)] = []

    init(model: AppModel) {
        self.model = model
    }

    func run(_ goal: Goal, on batch: Batch) {
        enqueue(goal.title) {
            let results = await Engine.run(goal, on: batch)
            self.finish(goal.title, results,
                        Report(results: results, batch: batch, goal: goal, options: RunOptions()))
        }
    }

    func run(_ recipe: Recipe, on batch: Batch) {
        enqueue(recipe.name) {
            let results = await Engine.run(recipe, on: batch)
            self.finish(recipe.name, results,
                        Report(results: results, batch: batch, goal: nil, options: RunOptions(),
                               combined: Engine.combinesFiles(recipe)))
        }
    }

    /// Jobs wait their turn, so two drops don't fight over the notice.
    private func enqueue(_ title: String, _ work: @escaping @MainActor () async -> Void) {
        queue.append { [weak self] in
            self?.show(title: title, detail: "Working…", working: true)
            await work()
        }
        guard job == nil else { return }
        job = Task {
            while !queue.isEmpty && !Task.isCancelled {
                await queue.removeFirst()()
            }
            // A cancelled loop mustn't forget a newer one.
            if !Task.isCancelled { job = nil }
        }
    }

    private func cancel() {
        queue = []
        job?.cancel()
        job = nil
        close()
    }

    private func finish(_ title: String, _ results: [FileResult], _ report: Report) {
        guard !Task.isCancelled, !results.isEmpty else { return }
        let entry = model.history.record(title, results: results)
        var report = report
        report.entry = entry
        let saved = results.flatMap(\.savedFiles)
        let locked = results.contains { if case .needsPassword = $0.outcome { return true } else { return false } }
        if locked && !model.isBusy {
            // The window can ask for the password.
            close()
            model.showWindow()
            model.screen = .done(report)
            return
        }
        self.report(title: title, results: results, saved: saved, entry: entry,
                    originals: report.originals)
    }

    /// Shows how a job went.
    /// - Parameter summary: words to use for the files that worked, in place of their names.
    func report(title: String, results: [FileResult], saved: [URL], entry: HistoryEntry?,
                originals: [URL] = [], summary: String? = nil) {
        self.entry = entry
        if !originals.isEmpty { unanswered.append((originals, entry)) }
        var detail: String
        if let summary {
            detail = summary
        } else if saved.count == 1 {
            detail = saved[0].lastPathComponent
        } else if saved.count > 1 {
            detail = "\(saved.count) new files"
        } else {
            detail = "Nothing to change"
        }
        for result in results {
            switch result.outcome {
            case .failed(let message), .needsPassword(let message): detail = message
            case .skipped(let message) where saved.isEmpty: detail = message
            case .saved(_, let note?): detail += "\n" + note
            default: break
            }
        }
        if !saved.isEmpty { Feedback.play(.done) }
        show(title: saved.isEmpty ? title : "Done: \(title)", detail: detail, files: saved,
             canUndo: entry != nil)
    }

    func say(_ title: String, _ detail: String) {
        show(title: title, detail: detail)
    }

    private func show(title: String, detail: String, working: Bool = false,
                      files: [URL] = [], canUndo: Bool = false) {
        notice.title = title
        notice.detail = detail
        notice.working = working
        notice.files = files
        notice.canUndo = canUndo
        notice.asking = working ? 0 : unanswered.reduce(0) { $0 + $1.originals.count }

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setContentSize(NSSize(width: NoticeView.width, height: NoticeView.height(notice.asking)))
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(CGPoint(x: area.maxX - panel.frame.width - 16, y: area.maxY - panel.frame.height - 16))
        }
        panel.orderFrontRegardless()

        hiding?.cancel()
        // A question stays until it is answered or closed.
        guard !working, notice.asking == 0 else { return }
        hiding = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { close() }
        }
    }

    private func close() {
        hiding?.cancel()
        panel?.orderOut(nil)
    }

    /// Closing the notice without answering keeps the originals.
    private func dismiss() {
        unanswered = []
        close()
    }

    private func answer(delete: Bool) {
        var problem: String?
        if delete {
            for item in unanswered {
                problem = model.history.bin(item.originals, for: item.entry) ?? problem
            }
        }
        unanswered = []
        show(title: delete ? "Moved to the Trash" : "Kept",
             detail: problem ?? (delete ? "The originals are in the Trash." : "Your originals are where they were."),
             files: notice.files, canUndo: delete && entry != nil)
    }

    private func makePanel() -> NSPanel {
        let view = NoticeView(notice: notice, show: { [weak self] in
            self?.model.reveal(self?.notice.files ?? [])
            self?.close()
        }, undo: { [weak self] in
            guard let self else { return }
            if let entry = self.entry {
                model.undo(entry)
                unanswered.removeAll { $0.entry?.id == entry.id }
                show(title: "Undone", detail: model.errorMessage
                     ?? (entry.renames.isEmpty ? "The new files are in the Trash." : "Everything is back where it was."))
            }
        }, cancel: { [weak self] in self?.cancel() }, close: { [weak self] in self?.dismiss() },
        answer: { [weak self] delete in self?.answer(delete: delete) })
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 130),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Drawn as active, or its buttons look switched off.
        panel.contentView = FirstClickHost(rootView: view.environment(\.controlActiveState, .key))
        return panel
    }
}

private struct NoticeView: View {
    @ObservedObject var notice: Notice
    let show: () -> Void
    let undo: () -> Void
    let cancel: () -> Void
    let close: () -> Void
    let answer: (Bool) -> Void

    static let width: CGFloat = 340
    static func height(_ asking: Int) -> CGFloat { asking > 0 ? 184 : 130 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if notice.working { ProgressView().controlSize(.small) }
                Text(notice.title).appFont(.strong).lineLimit(1)
                Spacer()
                if !notice.working {
                    Button(action: close) { Image(systemName: "xmark.circle.fill") }
                        .soundButtonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Close")
                }
            }
            Text(notice.detail)
                .appFont(.small)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            Spacer(minLength: 0)
            if notice.asking > 0 {
                Text(notice.asking == 1 ? "Keep the original file?"
                                        : "Keep the \(notice.asking) original files?")
                    .appFont(.strong)
                HStack {
                    Button("Keep") { answer(false) }
                    Button("Delete", role: .destructive) { answer(true) }
                        .foregroundStyle(.red)
                        .help("Moves to the Trash")
                }
                Divider()
            }
            HStack {
                if notice.working { Button("Cancel", action: cancel) }
                if !notice.files.isEmpty { Button("Show", action: show) }
                if notice.canUndo { Button("Undo", action: undo) }
            }
        }
        .padding(16)
        .frame(width: Self.width, height: Self.height(notice.asking), alignment: .topLeading)
        .background(GlassBackground(radius: 24))
        .glassButtons()
    }
}
