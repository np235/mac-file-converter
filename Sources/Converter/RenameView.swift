import ConverterEngine
import SwiftUI

/// Suggested names, which can be edited before anything is renamed.
struct RenameView: View {
    @EnvironmentObject private var model: AppModel
    let batch: Batch

    @State private var suggestions: [NameSuggestion] = []
    @State private var common = ""
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: "New names") { model.screen = .choose(batch) }
            Text("Check the names, change any you like, then press Rename.")
                .foregroundStyle(.secondary)

            if batch.urls.count > 1 {
                HStack {
                    TextField("Or number them all, e.g. Holiday", text: $common)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(number)
                    Button("Number them", action: number)
                        .disabled(common.isEmpty || !finished)
                }
            }

            ScrollView {
                VStack(spacing: 10) {
                    ForEach($suggestions) { $item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.url.lastPathComponent)
                                .appFont(.small)
                                .foregroundStyle(.secondary)
                            HStack {
                                TextField("New name", text: $item.name)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityLabel("New name for \(item.url.lastPathComponent)")
                                Text(".\(item.url.pathExtension)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if !finished {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Reading file \(suggestions.count + 1) of \(batch.urls.count)…")
                        }
                    }
                }
            }

            Button("Rename") { model.rename(suggestions, batch: batch) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!finished)
        }
        .controlSize(.large)
        .task {
            suggestions = []
            for url in batch.urls {
                let kind = batch.kind
                let next = await Task.detached { Renamer.suggest(for: url, kind: kind) }.value
                if Task.isCancelled { return }
                suggestions.append(next)
            }
            finished = true
        }
    }

    private func number() {
        guard !common.isEmpty else { return }
        for index in suggestions.indices {
            suggestions[index].name = "\(common) \(index + 1)"
        }
    }
}
