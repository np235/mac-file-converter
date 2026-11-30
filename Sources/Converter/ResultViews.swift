import ConverterEngine
import SwiftUI

struct WorkingView: View {
    @EnvironmentObject private var model: AppModel
    let current: Int
    let total: Int

    private var message: String {
        if model.isStopping { return "Stopping…" }
        return total > 1 ? "Working… \(current + 1) of \(total)" : "Working…"
    }

    var body: some View {
        VStack(spacing: 20) {
            if total > 1 {
                ProgressView(value: Double(current), total: Double(total))
                    .frame(maxWidth: 320)
            } else {
                ProgressView()
                    .controlSize(.large)
            }
            Text(message)
                .appFont(.title, weight: .regular)
            Button("Cancel", action: model.stop)
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)
                .disabled(model.isStopping)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DoneView: View {
    @EnvironmentObject private var model: AppModel
    let report: Report

    @State private var password = ""
    @State private var undone = false
    /// What was answered to "keep or delete?".
    @State private var answer: String?

    private var results: [FileResult] { report.results }
    private var saved: [URL] { results.flatMap(\.savedFiles) }

    private var failedCount: Int {
        results.filter { if case .failed = $0.outcome { return true } else { return false } }.count
    }

    private var lockedMessage: String? {
        for result in results {
            if case .needsPassword(let message) = result.outcome { return message }
        }
        return nil
    }

    private var title: String {
        if undone { return "Undone" }
        if lockedMessage != nil && saved.isEmpty { return "Password needed" }
        if report.stopped {
            return saved.count == 1 ? "Stopped after 1 new file" : "Stopped after \(saved.count) new files"
        }
        if saved.isEmpty { return failedCount > 0 ? "That didn't work" : "Nothing to change" }
        if failedCount > 0 { return "Done, with some problems" }
        if report.isRename { return saved.count == 1 ? "Renamed!" : "Renamed \(saved.count) files" }
        return saved.count == 1 ? "Done!" : "Done! \(saved.count) new files"
    }

    private var symbol: (String, Color) {
        if undone { return ("arrow.uturn.backward.circle.fill", .secondary) }
        if lockedMessage != nil { return ("lock.circle.fill", .orange) }
        if failedCount > 0 { return ("exclamationmark.circle.fill", .orange) }
        return ("checkmark.circle.fill", .brand)
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol.0)
                .font(.system(size: 56))
                .foregroundStyle(symbol.1)
                .accessibilityHidden(true)
            Text(title)
                .appFont(.huge)
                .accessibilityAddTraits(.isHeader)

            if let lockedMessage, report.goal != nil {
                VStack(spacing: 10) {
                    Text(lockedMessage)
                        .appFont(.large)
                        .multilineTextAlignment(.center)
                    HStack {
                        SecureField("Password", text: $password)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 240)
                            .onSubmit(unlock)
                        Button("Carry on", action: unlock)
                            .disabled(password.isEmpty)
                    }
                    .controlSize(.large)
                }
            }

            ScrollView {
                VStack(spacing: 8) {
                    if !undone {
                        // Locked files are explained above.
                        ForEach(results.filter {
                            if case .needsPassword = $0.outcome { return false } else { return true }
                        }) {
                            ResultRow(result: $0, combined: report.goal?.operation.combinesAll == true)
                        }
                    }
                }
            }

            if !undone {
                originalsQuestion
            }

            HStack(spacing: 12) {
                if !saved.isEmpty && !undone {
                    Button("Show in folder") { model.reveal(saved) }
                        .mainButton()
                        .keyboardShortcut(.defaultAction)
                    if let entry = report.entry {
                        Button("Undo") {
                            model.undo(entry)
                            undone = true
                        }
                        .help(report.isRename ? "Put the old names back" : "Move the new files to the Trash")
                    }
                }
                // After undoing, the same file can be turned into something else.
                if undone && model.stillThere(report.batch) != nil {
                    Button("Back") { model.goBack(to: report.batch) }
                        .mainButton()
                        .keyboardShortcut(.defaultAction)
                        .help("Choose something else for the same file")
                }
                Button("Convert another", action: model.startOver)
                    .keyboardShortcut(.cancelAction)
            }
            .controlSize(.large)
        }
    }

    @ViewBuilder
    private var originalsQuestion: some View {
        if let answer {
            Text(answer)
                .appFont(.large)
                .foregroundStyle(.secondary)
        } else {
            let originals = report.originals
            if !originals.isEmpty {
                let one = originals.count == 1
                VStack(spacing: 10) {
                    Text(one ? "Keep the original file?" : "Keep the \(originals.count) original files?")
                        .appFont(.heading)
                    Text("Deleted files go to the Trash, so you can get them back.")
                        .appFont(.small)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button(one ? "Keep original" : "Keep originals") {
                            answer = one ? "Original kept." : "Originals kept."
                        }
                        Button(one ? "Delete original" : "Delete originals", role: .destructive) {
                            if model.deleteOriginals(originals, for: report.entry) {
                                answer = one ? "Original moved to the Trash."
                                             : "Originals moved to the Trash."
                            } else {
                                answer = "Some originals were left where they are."
                            }
                        }
                        .foregroundStyle(.red)
                    }
                    .controlSize(.large)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .glassCard(20)
            }
        }
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        model.retry(report, password: password)
    }
}

struct ResultRow: View {
    let result: FileResult
    /// Several files became this one, so a before size would mislead.
    var combined = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .appFont(.strong)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .appFont(.small)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let file = result.savedFiles.first {
                Button("Open") { NSWorkspace.shared.open(file) }
            }
        }
        .padding(10)
        .glassCard(18)
        // A finished file can be dragged straight into an email or folder.
        .onDrag {
            result.savedFiles.first.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
        }
    }

    private var name: String {
        if let file = result.savedFiles.first { return file.lastPathComponent }
        return result.input.isFileURL ? result.input.lastPathComponent : result.input.absoluteString
    }

    private var detail: String {
        switch result.outcome {
        case .saved(let urls, let note):
            let url = urls[0]
            let new = formatBytes(OutputFile.size(of: url))
            let folder = url.deletingLastPathComponent().lastPathComponent
            var text = "\(new), saved in \(folder)"
            if !combined && result.input.isFileURL
                && FileManager.default.fileExists(atPath: result.input.path) {
                text = "\(formatBytes(OutputFile.size(of: result.input))) → \(text)"
            }
            if let note { text += "\n\(note)" }
            return text
        case .skipped(let reason), .failed(let reason), .needsPassword(let reason):
            return reason
        }
    }
}
