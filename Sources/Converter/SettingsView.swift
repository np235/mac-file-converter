import ConverterEngine
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    private enum Page: String, CaseIterable {
        case general = "General", wheel = "Wheels", sounds = "Sounds", recipes = "Recipes",
             folders = "Watched folders"
    }
    @State private var page = Page.general

    var body: some View {
        VStack(spacing: 14) {
            // A row of tabs: the system's tab bar hides them away in this kind of window,
            // and a segmented picker can't light up one tab at a time.
            HStack(spacing: 2) {
                ForEach(Page.allCases, id: \.self) { item in
                    TabButton(title: item.rawValue, chosen: page == item) { page = item }
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Settings page")

            Group {
                switch page {
                case .general: Scrolling { GeneralSettings(settings: settings) }
                case .wheel: Scrolling { WheelSettings(settings: settings) }
                case .sounds: Scrolling { SoundSettings(settings: settings) }
                // These have their own scrolling list, which takes up the spare room.
                case .recipes: RecipeSettings(settings: settings)
                case .folders: FolderSettings(settings: settings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(minWidth: 620, maxWidth: .infinity, minHeight: 500, maxHeight: .infinity)
        .environment(\.hoverGlows, true)
    }
}

private extension View {
    /// The chosen tab is already blue; a focus ring on another tab looks like a second choice.
    @ViewBuilder func noFocusRing() -> some View {
        if #available(macOS 14.0, *) { focusEffectDisabled() } else { self }
    }
}

/// One Settings tab: blue when chosen, pale blue under the pointer.
private struct TabButton: View {
    let title: String
    let chosen: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .appFont(.body, weight: chosen ? .semibold : .regular)
                .foregroundStyle(chosen ? Color.white : Color.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Capsule().fill(chosen ? Color.brand
                                                  : Color.brand.opacity(hovering ? 0.18 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(depth: 0.96))
        .noFocusRing()
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: chosen)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Scrolls a page that is taller than the window, so nothing is cut off.
private struct Scrolling<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical) {
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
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
            Note("Converter can change \(Engine.conversionRoutes().count) pairs of file types on this Mac, from \(Engine.inputTypeCount) types. Each pair is counted once.")
            Note("Everything happens on this Mac. Nothing is uploaded. Your original files are never changed, except when you choose to rename them.")
            Note("Extra formats: " + ExternalTool.allCases.filter { $0 != .gif2webp }.map {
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
        VStack(alignment: .leading, spacing: 10) {
            Note("Start dragging, then tap a key below while still holding the mouse button. Drop on a choice, or let go and use the arrow keys and Return. Click outside the wheel, or press Esc, to close it.")
            HStack(alignment: .firstTextBaseline) {
                Toggle("File type wheel", isOn: $settings.wheelEnabled)
                    .frame(width: 190, alignment: .leading)
                keyPicker("File type wheel key", $settings.wheelKey)
                    .disabled(!settings.wheelEnabled)
            }
            Note("Turns what you drag into JPEG, PDF, MP4 and other types.")
            HStack(alignment: .firstTextBaseline) {
                Toggle("File actions wheel", isOn: $settings.actionsEnabled)
                    .frame(width: 190, alignment: .leading)
                keyPicker("File actions wheel key", $settings.actionsKey)
                    .disabled(!settings.actionsEnabled)
            }
            Note("AirDrop, Cut, Copy, Move, Copy Path and Terminal, for any file or folder. The two wheels always use different keys.")
            Toggle("Cut files with ⌘X in Finder", isOn: $settings.cutShortcut)
            Note("Cut with ⌘X or the wheel, open a folder, then press ⌘V or right-click and choose Paste Item. Needs Converter on in Privacy & Security, \(CutKeys.settingsName).")
            Button("Allow cut and paste") { CutKeys.askToBeAllowed() }
            if TerminalApp.iTerm.isInstalled {
                Picker("Open folders in", selection: $settings.terminal) {
                    ForEach(TerminalApp.allCases) { Text($0.title).tag($0) }
                }
                .hoverLight()
                .frame(maxWidth: 300)
            }
            Divider()
            WheelTypePicker(settings: settings)
            Divider()
            Note("The wheels shouldn't need any permission. If one never appears, allow Converter under Input Monitoring, then quit and reopen it.")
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

    private func keyPicker(_ label: String, _ key: Binding<WheelKey>) -> some View {
        Picker(label, selection: key) {
            ForEach(WheelKey.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .accessibilityLabel(label)
        .hoverLight()
        .frame(width: 160)
    }
}

/// Which file types go on the file type wheel, for each kind of file.
private struct WheelTypePicker: View {
    @ObservedObject var settings: AppSettings
    @State private var kind = FileKind.image

    private var all: [String] { Engine.allTypes(for: kind) }
    private var chosen: [String] { settings.wheelTypes[kind] ?? Engine.standardWheelTypes(for: kind) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("On the file type wheel").appFont(.strong)
            Note("Pick up to \(Engine.wheelLimit) types for each kind of file. Everything else is in the app, and the middle of the wheel opens it.")
            HStack {
                Picker("For", selection: $kind) {
                    ForEach(FileKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .hoverLight()
                .frame(width: 220)
                Spacer()
                Button("Use the usual ones") { settings.wheelTypes[kind] = nil }
                    .disabled(settings.wheelTypes[kind] == nil)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], alignment: .leading,
                      spacing: 6) {
                ForEach(all, id: \.self) { type in
                    let isOn = chosen.contains(type)
                    Toggle(type, isOn: Binding(get: { isOn }, set: { set(type, $0) }))
                        // Full wheel, or the last one left.
                        .disabled(isOn ? chosen.count == 1 : chosen.count >= Engine.wheelLimit)
                }
            }
            Note("\(chosen.count) of \(Engine.wheelLimit) chosen. A file's own type is never shown.")
        }
    }

    private func set(_ type: String, _ on: Bool) {
        var list = chosen.filter { $0 != type }
        if on { list.append(type) }
        // Kept in the usual order.
        list = all.filter(list.contains)
        settings.wheelTypes[kind] = list == Engine.standardWheelTypes(for: kind) ? nil : list
    }
}

private struct SoundSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Play sounds", isOn: $settings.soundsOn)
            Note("Pick a sound for each moment, or switch it off. Press ▶ to hear it.")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(SoundMoment.allCases) { moment in
                    row(moment)
                }
            }
            .disabled(!settings.soundsOn)
            Divider()
            Note("Sounds stay silent while your Mac is muted, or when “Play user interface sound effects” is off in System Settings > Sound. On a Force Touch trackpad you also feel a light tap.")
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private func row(_ moment: SoundMoment) -> some View {
        let current = settings.sound(moment)
        return GridRow {
            Toggle(moment.title, isOn: Binding(
                get: { settings.sound(moment).isOn },
                set: { on in settings.setSound(moment) { $0.isOn = on } }))
            Picker("Sound for \(moment.title.lowercased())", selection: Binding(
                get: { settings.sound(moment).sound },
                set: { choice in
                    settings.setSound(moment) { $0.sound = choice }
                    Sounds.shared.preview(choice, volume: settings.sound(moment).volume,
                                          frequent: moment.isFrequent)
                })) {
                Section("Made by Converter") {
                    ForEach(SoundChoice.allCases.filter(\.isMade)) { Text($0.title).tag($0) }
                }
                Section("Mac sounds") {
                    ForEach(SoundChoice.allCases.filter { !$0.isMade }) { Text($0.title).tag($0) }
                }
            }
            .labelsHidden()
            .hoverLight()
            .frame(width: 140)
            Button {
                Sounds.shared.preview(current.sound, volume: current.volume, frequent: moment.isFrequent)
            } label: {
                Image(systemName: "play.fill")
            }
            .help("Hear it")
            // It plays the chosen sound instead of the button sound.
            .environment(\.buttonSoundsOff, true)
            .accessibilityLabel("Hear the sound for \(moment.title.lowercased())")
            Slider(value: Binding(
                get: { settings.sound(moment).volume },
                set: { level in settings.setSound(moment) { $0.volume = level } }), in: 0.05...1)
                .frame(width: 110)
                .accessibilityLabel("Volume for \(moment.title.lowercased())")
        }
    }
}

private struct RecipeSettings: View {
    @ObservedObject var settings: AppSettings

    @State private var name = ""
    @State private var kind = FileKind.image
    @State private var steps: [String] = []

    private var available: [Goal] { Engine.recipeSteps(for: kind) }

    private func title(_ id: String, _ kind: FileKind) -> String {
        Engine.stepTitle(id, kind: kind)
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
                .hoverLight()
                .frame(width: 180)
                .onChange(of: kind) { _ in steps = [] }
            }
            HStack {
                Menu("Add a step") {
                    ForEach(available) { goal in
                        Button(goal.title) { steps.append(goal.id) }
                    }
                }
                .hoverLight()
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
                                 + (choices(rule.kind).first { $0.0 == rule.action }?.1 ?? Engine.stepTitle(rule.action, kind: rule.kind)))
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
                .hoverLight()
                .frame(width: 180)
                .onChange(of: kind) { _ in action = "" }
            }
            HStack {
                Picker("Do this", selection: $action) {
                    Text("Choose…").tag("")
                    ForEach(choices(kind), id: \.0) { Text($0.1).tag($0.0) }
                }
                .hoverLight()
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
