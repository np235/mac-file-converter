import ConverterEngine
import SwiftUI

/// Shown after a drop: what was dropped, the types it can become, and the other jobs.
struct ChooseView: View {
    @EnvironmentObject private var model: AppModel
    let batch: Batch

    /// The job whose choices are showing.
    @State private var open: String?
    @State private var showCustom = false
    @State private var showOrder = false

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
                    .controlSize(.large)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle("Convert to")
                        ChoiceGrid(goals: Engine.formatChoices(for: batch), batch: batch, large: true)
                    }
                    tools
                    if !recipes.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle("My recipes")
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                                ForEach(recipes) { recipe in
                                    Chip(title: recipe.name, large: true) { model.run(recipe, on: batch) }
                                        .help("\(recipe.steps.count) steps in one go")
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }
        }
        .sheet(isPresented: $showOrder) {
            OrderView(batch: batch).environmentObject(model)
        }
    }

    /// Files on disk can also be shared, copied or moved as they are.
    private var hasFiles: Bool { batch.urls.contains(where: \.isFileURL) }
    private static let actionsID = "file-actions"

    /// One pane with a row for each job, then the file actions.
    @ViewBuilder
    private var tools: some View {
        let groups = Engine.toolGroups(for: batch)
        if !groups.isEmpty || hasFiles {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Tools")
                VStack(spacing: 0) {
                    ForEach(groups) { group in
                        if group.id != groups.first?.id {
                            Divider().padding(.leading, 62)
                        }
                        ToolRow(title: group.title, detail: group.detail, symbol: group.symbol,
                                runsStraightAway: group.runsStraightAway, isOpen: open == group.id) { press(group) }
                        if open == group.id {
                            choices(group)
                                .padding(.leading, 62)
                                .padding(.trailing, 14)
                                .padding(.bottom, 14)
                                .transition(.opacity)
                        }
                    }
                    if hasFiles {
                        if !groups.isEmpty { Divider().padding(.leading, 62) }
                        ToolRow(title: "File actions", detail: "AirDrop, copy, move, or open in Terminal",
                                symbol: "ellipsis.circle", runsStraightAway: false,
                                isOpen: open == Self.actionsID) { toggle(Self.actionsID) }
                        if open == Self.actionsID {
                            fileActions
                                .padding(.leading, 62)
                                .padding(.trailing, 14)
                                .padding(.bottom, 14)
                                .transition(.opacity)
                        }
                    }
                }
                .glassCard(22)
            }
        }
    }

    private var fileActions: some View {
        GlassGroup {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                ForEach(FileAction.allCases) { action in
                    Chip(title: action.title, symbol: action.symbol) {
                        model.fileAction(action, batch.urls)
                    }
                    .help(action.detail)
                }
            }
        }
    }

    private func toggle(_ id: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            open = open == id ? nil : id
            showCustom = false
        }
    }

    private func choices(_ group: ToolGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ChoiceGrid(goals: group.tools, batch: batch) {
                if group.hasCustom {
                    Chip(title: "Custom…", chosen: showCustom) { showCustom.toggle() }
                }
            }
            if group.hasCustom && showCustom {
                ImageOptionsView(batch: batch)
            }
        }
    }

    private func press(_ group: ToolGroup) {
        if group.runsStraightAway {
            model.select(group.tools[0], on: batch)
        } else {
            toggle(group.id)
        }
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

/// A job: icon, name, and either an arrow (does it) or a chevron (shows choices).
private struct ToolRow: View {
    let title: String
    let detail: String
    let symbol: String
    let runsStraightAway: Bool
    let isOpen: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button {
            Feedback.play(.buttonPress)
            action()
        } label: {
            HStack(spacing: 14) {
                IconBadge(symbol: symbol, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).appFont(.large, weight: .semibold)
                    Text(detail)
                        .appFont(.small)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .foregroundStyle(hovering || isOpen ? Color.brand : Color.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .opacity(runsStraightAway && !hovering ? 0.5 : 1)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.brand.opacity(hovering ? 0.16 : 0))
                    .padding(4)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(depth: 0.985))
        .magnetic(1.5)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .accessibilityValue(runsStraightAway ? "" : isOpen ? "Open" : "Closed")
    }
}

/// A set of choices, with the predicted size of the one under the pointer.
private struct ChoiceGrid<Extra: View>: View {
    @EnvironmentObject private var model: AppModel
    let goals: [Goal]
    let batch: Batch
    var large = false
    @ViewBuilder var extra: () -> Extra

    @State private var hovered: String?
    @State private var estimate: String?
    @State private var guessing: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GlassGroup {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: large ? 82 : 118), spacing: 8)],
                          spacing: 8) {
                    ForEach(goals) { goal in
                        Chip(title: goal.title, large: large) {
                            guessing?.cancel()
                            model.select(goal, on: batch)
                        }
                        .help(goal.detail)
                        .onHover { hover(goal, $0) }
                    }
                    extra()
                }
            }
            // Always there, so nothing jumps when it fills in.
            Text(estimate ?? " ")
                .appFont(.small, weight: .semibold)
                .foregroundStyle(Color.brand)
                .frame(height: 16)
        }
        .onDisappear { guessing?.cancel() }
    }

    private func hover(_ goal: Goal, _ inside: Bool) {
        if !inside {
            guard hovered == goal.id else { return }
            hovered = nil
            estimate = nil
            guessing?.cancel()
            return
        }
        hovered = goal.id
        estimate = nil
        guessing?.cancel()
        guessing = Task {
            // Waits for the pointer to settle before doing any work.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled,
                  let bytes = await Engine.estimatedSize(goal, on: batch),
                  !Task.isCancelled else { return }
            estimate = "\(goal.title): about \(formatBytes(bytes))"
        }
    }
}

extension ChoiceGrid where Extra == EmptyView {
    init(goals: [Goal], batch: Batch, large: Bool = false) {
        self.init(goals: goals, batch: batch, large: large) { EmptyView() }
    }
}

/// A small capsule button. Large ones are glass; small ones sit on a glass pane already.
private struct Chip: View {
    let title: String
    var symbol: String?
    var large = false
    var chosen = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button {
            Feedback.play(.buttonPress)
            action()
        } label: {
            label
        }
        .buttonStyle(PressStyle())
        .scaleEffect(hovering ? 1.04 : 1)
        .magnetic(large ? 3 : 2)
        .animation(.spring(response: 0.28, dampingFraction: 0.65), value: hovering)
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var label: some View {
        let lit = hovering || chosen
        let text = HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(title)
        }
            .appFont(large ? .large : .body, weight: .semibold)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: large ? 46 : 32)
        if large {
            text.glassCard(23, active: lit, interactive: true)
                .contentShape(Capsule())
        } else {
            text.foregroundStyle(lit ? Color.white : Color.primary)
                .background(Capsule().fill(lit ? Color.brand : Color.primary.opacity(0.09)))
                .contentShape(Capsule())
        }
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
            .scrollContentBackground(.hidden)
            .glassCard(18)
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
