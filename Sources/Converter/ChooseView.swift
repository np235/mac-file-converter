import ConverterEngine
import SwiftUI

/// Shown after a drop: what was dropped, and big plain-language buttons.
struct ChooseView: View {
    @EnvironmentObject private var model: AppModel
    let batch: Batch

    @State private var showMore = false

    private var goals: [Goal] { Engine.goals(for: batch) }

    private var heading: String {
        if batch.urls.count > 1 { return "\(batch.urls.count) files" }
        let url = batch.urls[0]
        return url.isFileURL ? url.lastPathComponent : (url.host ?? url.absoluteString)
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                if batch.kind == .webPage {
                    Image(systemName: "globe")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Text(heading)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Cancel", action: model.startOver)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.large)
            }

            if batch.kind == .image {
                ThumbnailStrip(urls: batch.urls)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(MainAction.allCases, id: \.self) { action in
                        section(action)
                    }

                    if batch.kind == .image {
                        Button(showMore ? "Fewer options" : "More options") {
                            showMore.toggle()
                        }
                        .buttonStyle(.link)

                        if showMore {
                            MoreOptionsView(batch: batch)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
        }
    }

    @ViewBuilder
    private func section(_ action: MainAction) -> some View {
        let matching = goals.filter { $0.action == action }
        if !matching.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(action.rawValue)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                    ForEach(matching) { goal in
                        GoalButton(goal: goal) { model.run(goal, on: batch) }
                    }
                }
            }
        }
    }
}

struct GoalButton: View {
    let goal: Goal
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: goal.symbol)
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(goal.title)
                        .font(.title3.weight(.semibold))
                    Text(goal.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 78, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.accentColor.opacity(hovering ? 0.16 : 0.07))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Advanced choices for people who know which format they want.
struct MoreOptionsView: View {
    @EnvironmentObject private var model: AppModel
    let batch: Batch

    @State private var format = OutputFormat.jpeg
    @State private var quality = 0.85
    @State private var maxSize = 0   // 0 keeps the original size

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Format", selection: $format) {
                ForEach(OutputFormat.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Longest side", selection: $maxSize) {
                Text("Keep original").tag(0)
                ForEach([3840, 2048, 1280, 640], id: \.self) { Text("\($0) pixels").tag($0) }
            }
            if format.isLossy {
                HStack {
                    Slider(value: $quality, in: 0.1...1) { Text("Quality") }
                    Text("\(Int((quality * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
            }
            Button("Convert") {
                let goal = Goal(
                    id: "custom", action: .convert, title: "Convert", detail: "",
                    symbol: "slider.horizontal.3",
                    settings: ConversionSettings(format: format, quality: quality,
                                                 maxPixelSize: maxSize == 0 ? nil : maxSize))
                model.run(goal, on: batch)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: 360)
    }
}
