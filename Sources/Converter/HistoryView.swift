import ConverterEngine
import SwiftUI

/// Recent work, with a way back.
struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var history: History

    var body: some View {
        VStack(spacing: 14) {
            ScreenHeader(title: "Recent", action: model.startOver)
            if history.entries.isEmpty {
                Spacer()
                Text("Nothing yet. Files you make will show up here.")
                    .appFont(.large)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(history.entries) { entry in
                            HistoryRow(entry: entry)
                        }
                    }
                }
                Button("Clear this list") { history.clear() }
                    .help("Only empties the list. Your files stay.")
            }
        }
    }
}

private struct HistoryRow: View {
    @EnvironmentObject private var model: AppModel
    let entry: HistoryEntry

    private var files: [URL] { entry.made + entry.renames.map(\.to) }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(files.count == 1 ? files[0].lastPathComponent : "\(files.count) files")
                    .appFont(.strong)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(entry.title), \(entry.date.formatted(.relative(presentation: .named)))")
                    .appFont(.small)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Show") { model.reveal(files) }
            Button("Undo") { model.undo(entry) }
                .help(!entry.renames.isEmpty ? "Put them back as they were"
                      : entry.binned?.isEmpty == false ? "Bring back the original and remove the new file"
                      : "Move these new files to the Trash")
        }
        .padding(10)
        .glassCard(18)
        .onDrag {
            files.first.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
        }
    }
}
