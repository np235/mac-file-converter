import ConverterEngine
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    private enum Page: String, CaseIterable {
        case general = "General", wheel = "Wheel", recipes = "Recipes", folders = "Watched folders"
    }
    @State private var page = Page.general

    var body: some View {
        VStack(spacing: 14) {
            // A plain row of tabs: the system's tab bar hides them away in this kind of window.
            Picker("Settings page", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 440)

            Group {
                switch page {
                case .general: GeneralSettings(settings: settings)
                case .wheel: WheelSettings(settings: settings)
                case .recipes: RecipeSettings(settings: settings)
                case .folders: FolderSettings(settings: settings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(20)
        .frame(width: 600, height: 480)
    }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .appFont(.small)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Bigger text", isOn: $settings.bigText)
            Toggle("Show an icon in the menu bar", isOn: $settings.menuBarIcon)
            Note("With the icon on, Converter keeps running after you close the window, so the wheel and watched folders keep working. Right-click the icon to quit.")
            Toggle("Open Converter when I log in", isOn: Binding(
                get: { settings.opensAtLogin }, set: { settings.opensAtLogin = $0 }))
            Divider()
            Note("Everything happens on this Mac. Nothing is uploaded. Your original files are never changed, except when you choose to rename them.")
            Note("Extra formats: " + ExternalTool.allCases.map {
                "\($0.rawValue) \($0.isInstalled ? "installed" : "not installed")"
            }.joined(separator: ", "))
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }
}

private struct WheelSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Use the wheel", isOn: $settings.wheelEnabled)
            Note("Start dragging a file, then tap the key below while still holding the mouse button. Drop the file on a file type. You can also let go, then use the arrow keys and Return. Esc closes the wheel.")
            Picker("Wheel key", selection: $settings.wheelKey) {
                ForEach(WheelKey.allCases) { Text($0.title).tag($0) }
            }
            .frame(maxWidth: 300)
            .disabled(!settings.wheelEnabled)
            Divider()
            Note("The wheel shouldn't need any permission. If it never appears, allow Converter under Input Monitoring, then quit and reopen it.")
            Button("Open Input Monitoring settings") {
                // Adds Converter to the list, ready to be switched on.
                _ = CGRequestListenEventAccess()
                if let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                    NSWorkspace.shared.open(pane)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }
}

private struct RecipeSettings: View {
    @ObservedObject var settings: AppSettings

    @State private var name = ""
    @State private var kind = FileKind.image
    @State private var steps: [String] = []

    private var available: [Goal] { Engine.recipeSteps(for: kind) }

    private func title(_ id: String, _ kind: FileKind) -> String {
        // A step may belong to the file type an earlier step produced.
        ([kind] + FileKind.allCases).lazy
            .compactMap { Engine.recipeSteps(for: $0).first { $0.id == id }?.title }
            .first ?? id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Note("A recipe runs several steps as one button. It appears when you drop that type of file.")
            List {
                if settings.recipes.isEmpty { Text("No recipes yet.").foregroundStyle(.secondary) }
                ForEach(settings.recipes) { recipe in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(recipe.name).appFont(.strong)
                            Note("\(recipe.kind.label): "
                                 + recipe.steps.map { title($0, recipe.kind) }.joined(separator: " → "))
                        }
                        Spacer()
                        Button("Delete") {
                            settings.recipes.removeAll { $0.id == recipe.id }
                            settings.watchRules.removeAll { $0.action == recipe.id.uuidString }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .glassCard(18)
            .frame(minHeight: 120)

            Text("New recipe").appFont(.strong)
            HStack {
                TextField("Name, e.g. Ready to post", text: $name)
                    .textFieldStyle(.roundedBorder)
                Picker("For", selection: $kind) {
                    ForEach(FileKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .frame(width: 180)
                .onChange(of: kind) { _ in steps = [] }
            }
            HStack {
                Menu("Add a step") {
                    ForEach(available) { goal in
                        Button("\(goal.action.rawValue): \(goal.title)") { steps.append(goal.id) }
                    }
                }
                .frame(width: 150)
                Text(steps.isEmpty ? "No steps yet"
                                   : steps.map { title($0, kind) }.joined(separator: " → "))
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
                Spacer()
                if !steps.isEmpty { Button("Remove last") { steps.removeLast() } }
                Button("Save recipe") {
                    settings.recipes.append(Recipe(name: name.trimmingCharacters(in: .whitespaces),
                                                   kind: kind, steps: steps))
                    name = ""
                    steps = []
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || steps.isEmpty)
            }
        }
        .padding(8)
    }
}

private struct FolderSettings: View {
    @ObservedObject var settings: AppSettings

    @State private var folder: URL?
    @State private var kind = FileKind.image
    @State private var action = ""

    private func choices(_ kind: FileKind) -> [(String, String)] {
        settings.recipes.filter { $0.kind == kind }.map { ($0.id.uuidString, "Recipe: \($0.name)") }
            + Engine.recipeSteps(for: kind).filter { $0.action != .combine }.map { ($0.id, $0.title) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Note("When a new file arrives in a watched folder, Converter handles it and puts the result in a “\(FolderWatcher.outputName)” folder inside. Files already there are left alone. Converter must be running.")
            List {
                if settings.watchRules.isEmpty { Text("No watched folders.").foregroundStyle(.secondary) }
                ForEach($settings.watchRules) { $rule in
                    HStack {
                        Toggle("", isOn: $rule.isOn)
                            .labelsHidden()
                            .accessibilityLabel("Watch \(rule.folder.lastPathComponent)")
                        VStack(alignment: .leading) {
                            Text(rule.folder.lastPathComponent).appFont(.strong)
                            Note("New \(rule.kind.title(count: 2).dropFirst(2)) → "
                                 + (choices(rule.kind).first { $0.0 == rule.action }?.1 ?? rule.action))
                        }
                        .help(rule.folder.path)
                        Spacer()
                        Button("Delete") { settings.watchRules.removeAll { $0.id == rule.id } }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .glassCard(18)
            .frame(minHeight: 140)

            Text("Watch another folder").appFont(.strong)
            HStack {
                Button(folder?.lastPathComponent ?? "Choose folder…", action: chooseFolder)
                Picker("For", selection: $kind) {
                    ForEach(FileKind.allCases.filter { $0 != .webPage }, id: \.self) {
                        Text($0.label).tag($0)
                    }
                }
                .frame(width: 180)
                .onChange(of: kind) { _ in action = "" }
            }
            HStack {
                Picker("Do this", selection: $action) {
                    Text("Choose…").tag("")
                    ForEach(choices(kind), id: \.0) { Text($0.1).tag($0.0) }
                }
                Button("Start watching") {
                    guard let folder else { return }
                    settings.watchRules.append(WatchRule(folder: folder, kind: kind, action: action))
                    self.folder = nil
                    action = ""
                }
                .disabled(folder == nil || action.isEmpty)
            }
        }
        .padding(8)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Watch"
        if panel.runModal() == .OK { folder = panel.url }
    }
}
