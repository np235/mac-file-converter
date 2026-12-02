import ConverterEngine
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 16) {
            if let message = model.errorMessage {
                ErrorBanner(message: message) { model.errorMessage = nil }
            }

            switch model.screen {
            case .drop:
                DropView(isTargeted: isTargeted)
            case .pick(let batches):
                PickView(batches: batches)
            case .choose(let batch):
                ChooseView(batch: batch)
                    // Resets "More options" when new files arrive.
                    .id(batch.urls)
            case .ask(let batch, let goal):
                AskView(batch: batch, goal: goal)
            case .working(let current, let total):
                WorkingView(current: current, total: total)
            case .done(let report):
                DoneView(report: report)
                    // A new result asks its own question.
                    .id(report.entry?.id)
            case .editor(let batch, let goal):
                EditorView(batch: batch, goal: goal)
                    .id(batch.urls)
            case .rename(let batch):
                RenameView(batch: batch)
                    .id(batch.urls)
            case .history:
                HistoryView(history: model.history)
            }
        }
        .appFont(.body)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .overlay {
            // The first screen has its own highlight.
            if isTargeted, model.screen != .drop, !model.isBusy {
                DropHint()
            }
        }
        // The whole window accepts files and web links on every screen.
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls)
        } isTargeted: {
            isTargeted = $0
        }
    }
}

struct ErrorBanner: View {
    let message: String
    let close: () -> Void

    var body: some View {
        HStack {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .appFont(.large)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark.circle.fill")
                    .appFont(.large)
                    .foregroundStyle(.secondary)
            }
            .soundButtonStyle(.plain)
            .accessibilityLabel("Close message")
        }
        .padding(12)
        .background(Color.orange.opacity(0.22), in: Capsule())
        .glassCard(24)
    }
}

/// Shown when dragging new files over a later screen.
struct DropHint: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 20)
            .fill(.regularMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color.brand, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
            )
            .overlay(
                Text("Drop to use these instead")
                    .appFont(.title)
            )
            .padding(12)
            .allowsHitTesting(false)
    }
}

/// Title and a way back, shared by the smaller screens.
struct ScreenHeader: View {
    let title: String
    var back = "Back"
    let action: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .appFont(.title)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(back, action: action)
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)
        }
    }
}
