import ConverterEngine
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 16) {
            if let message = model.errorMessage {
                HStack {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        model.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close message")
                }
                .padding(12)
                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
            }

            switch model.screen {
            case .drop:
                DropView(isTargeted: isTargeted)
            case .choose(let batch):
                ChooseView(batch: batch)
                    // Resets "More options" when new files arrive.
                    .id(batch.urls)
            case .working(let current, let total):
                WorkingView(current: current, total: total)
            case .done(let results, let stopped):
                DoneView(results: results, stopped: stopped)
            }
        }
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

/// Shown when dragging new files over a later screen.
struct DropHint: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 20)
            .fill(.regularMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
            )
            .overlay(
                Text("Drop to use these instead")
                    .font(.title.weight(.semibold))
            )
            .padding(12)
            .allowsHitTesting(false)
    }
}
