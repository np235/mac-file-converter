import ConverterEngine
import SwiftUI

struct WorkingView: View {
    @EnvironmentObject private var model: AppModel
    let current: Int
    let total: Int

    private var message: String {
        if model.isStopping { return "Stopping…" }
        return total > 1 ? "Working on file \(current + 1) of \(total)…" : "Working…"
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
                .font(.title2)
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
    let results: [FileResult]
    let stopped: Bool

    private var savedCount: Int {
        results.filter { if case .saved = $0.outcome { return true } else { return false } }.count
    }

    private var failedCount: Int {
        results.filter { if case .failed = $0.outcome { return true } else { return false } }.count
    }

    private var title: String {
        if stopped {
            return savedCount == 1 ? "Stopped after 1 new file" : "Stopped after \(savedCount) new files"
        }
        if savedCount == 0 {
            return failedCount > 0 ? "That didn't work" : "Nothing to change"
        }
        if failedCount > 0 { return "Done, with some problems" }
        return savedCount == 1 ? "Done!" : "Done! \(savedCount) new files"
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: failedCount > 0 ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(failedCount > 0 ? Color.orange : Color.green)
                .accessibilityHidden(true)
            Text(title)
                .font(.largeTitle.weight(.semibold))

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(results) { ResultRow(result: $0) }
                }
            }

            HStack(spacing: 12) {
                if savedCount > 0 {
                    Button("Show in folder") { model.showInFolder(results) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                Button("Convert another", action: model.startOver)
                    .keyboardShortcut(.cancelAction)
            }
            .controlSize(.large)
        }
    }
}

struct ResultRow: View {
    let result: FileResult

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private var name: String {
        if case .saved(let url) = result.outcome { return url.lastPathComponent }
        return result.input.isFileURL ? result.input.lastPathComponent : result.input.absoluteString
    }

    private var detail: String {
        switch result.outcome {
        case .saved(let url):
            let new = format(OutputFile.size(of: url))
            let folder = url.deletingLastPathComponent().lastPathComponent
            guard result.input.isFileURL else { return "\(new), saved in \(folder)" }
            return "\(format(OutputFile.size(of: result.input))) → \(new), saved in \(folder)"
        case .skipped(let reason), .failed(let reason):
            return reason
        }
    }

    private func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
