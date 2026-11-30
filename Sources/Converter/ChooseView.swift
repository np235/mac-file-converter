import ConverterEngine
import SwiftUI

/// Shown after a drop: what was dropped, and big plain-language buttons.
struct ChooseView: View {
    @EnvironmentObject private var model: AppModel
    let batch: Batch

    @State private var showMore = false
    @State private var showOrder = false

    private var goals: [Goal] { Engine.goals(for: batch) }

    private var heading: String {
        if batch.urls.count > 1 { return batch.kind.title(count: batch.urls.count).capitalizedFirst }
        let url = batch.urls[0]
        return url.isFileURL ? url.lastPathComponent : (url.host ?? url.absoluteString)
    }

    private var recipes: [Recipe] { model.settings.recipes.filter { $0.kind == batch.kind } }

    var body: some View {
        VStack(spacing: 16) {
            ScreenHeader(title: heading, back: "Cancel", action: model.startOver)

            if batch.kind != .webPage {
                ThumbnailStrip(urls: batch.urls)
            }
            if batch.urls.count > 1 {
                Button("Change the order or remove some") { showOrder = true }
                    .buttonStyle(.link)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !recipes.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionTitle("My recipes")
                            grid {
                                ForEach(recipes) { recipe in
                                    BigButton(title: recipe.name,
                                              detail: "\(recipe.steps.count) steps in one go",
                                              symbol: "wand.and.stars", estimate: nil) {
                                        model.run(recipe, on: batch)
                                    }
                                }
                            }
                        }
                    }

                    ForEach(MainAction.allCases, id: \.self) { action in
                        section(action.rawValue, goals.filter { $0.isMain && $0.action == action })
                    }

                    if batch.kind != .webPage {
                        Button(showMore ? "Fewer options" : "More options") {
                            showMore.toggle()
                        }
                        .buttonStyle(.link)
                    }
                    if showMore {
                        presets
                        ForEach(MainAction.allCases, id: \.self) { action in
                            section(action == .tidy ? "More tidying up" : "More: \(action.rawValue.lowercased())",
                                    goals.filter { !$0.isMain && $0.action == action })
                        }
                        if batch.kind == .image {
                            ImageOptionsView(batch: batch)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
        }
        .sheet(isPresented: $showOrder) {
            OrderView(batch: batch).environmentObject(model)
        }
    }

    @ViewBuilder
    private var presets: some View {
        let list = Engine.presets(for: batch)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Ready for")
                HStack {
                    ForEach(list, id: \.name) { preset in
                        Button(preset.name) { model.select(preset.goal, on: batch) }
                            .controlSize(.large)
                            .help(preset.goal.detail)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ matching: [Goal]) -> some View {
        if !matching.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title)
                grid {
                    ForEach(matching) { goal in
                        GoalButton(goal: goal, batch: batch)
                    }
                }
            }
        }
    }

    private func grid<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12, content: content)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .appFont(.strong)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A button for one goal. Hovering predicts the new size.
struct GoalButton: View {
    @EnvironmentObject private var model: AppModel
    let goal: Goal
    let batch: Batch

    @State private var estimate: String?
    @State private var guessing: Task<Void, Never>?

    var body: some View {
        BigButton(title: goal.title, detail: goal.detail, symbol: goal.symbol, estimate: estimate) {
            guessing?.cancel()
            model.select(goal, on: batch)
        }
        .onHover { inside in
            guard inside else {
                guessing?.cancel()
                return
            }
            guard estimate == nil else { return }
            guessing = Task {
                // Waits for the pointer to settle before doing any work.
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled,
                      let bytes = await Engine.estimatedSize(goal, on: batch),
                      !Task.isCancelled else { return }
                estimate = "About \(formatBytes(bytes))"
            }
        }
        .onDisappear { guessing?.cancel() }
    }
}

struct BigButton: View {
    let title: String
    let detail: String
    let symbol: String
    let estimate: String?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 24))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .appFont(.large, weight: .semibold)
                    if !detail.isEmpty {
                        Text(detail)
                            .appFont(.small)
                            .foregroundStyle(.secondary)
                    }
                    if let estimate {
                        Text(estimate)
                            .appFont(.small, weight: .semibold)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .multilineTextAlignment(.leading)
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

/// Reorder or remove files before joining them.
struct OrderView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let batch: Batch

    @State private var urls: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Drag to change the order")
                .appFont(.heading)
            List {
                ForEach(urls, id: \.self) { url in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button {
                            urls.removeAll { $0 == url }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .disabled(urls.count == 1)
                        .accessibilityLabel("Remove \(url.lastPathComponent)")
                    }
                    .appFont(.body)
                    .accessibilityElement(children: .contain)
                }
                .onMove { urls.move(fromOffsets: $0, toOffset: $1) }
            }
            HStack {
                Button("Sort by name") {
                    urls.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Done") {
                    dismiss()
                    model.screen = .choose(Batch(kind: batch.kind, urls: urls))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440, height: 420)
        .onAppear { urls = batch.urls }
    }
}
