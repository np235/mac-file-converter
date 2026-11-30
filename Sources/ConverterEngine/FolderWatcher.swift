import Foundation

/// "When a new file of this kind lands in this folder, press this button."
public struct WatchRule: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var folder: URL
    public var kind: FileKind
    /// A goal id, or a recipe's id.
    public var action: String
    public var isOn: Bool

    public init(id: UUID = UUID(), folder: URL, kind: FileKind, action: String, isOn: Bool = true) {
        self.id = id
        self.folder = folder
        self.kind = kind
        self.action = action
        self.isOn = isOn
    }
}

/// Call `check` every few seconds. Results go into a "Converted" folder inside
/// the watched one, so they are never picked up again.
@MainActor
public final class FolderWatcher {
    public static let outputName = "Converted"

    private struct State {
        var rule: WatchRule
        /// Files already there, or already handled.
        var seen: Set<String>
        /// New files and their last size, to wait until copying finishes.
        var waiting: [String: Int] = [:]
    }

    private var states: [UUID: State] = [:]
    private var busy = false

    public init() {}

    public func check(_ rules: [WatchRule], recipes: [Recipe]) async -> [(WatchRule, [FileResult])] {
        guard !busy else { return [] }
        busy = true
        defer { busy = false }

        let active = rules.filter(\.isOn)
        states = states.filter { id, _ in active.contains { $0.id == id } }
        var done: [(WatchRule, [FileResult])] = []

        for rule in active {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: rule.folder, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]) else { continue }
            let matching = files.filter { url in
                (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
                    && (try? Engine.kind(of: url)) == rule.kind
            }
            // A new or changed rule ignores what is already in the folder.
            guard var state = states[rule.id], state.rule == rule else {
                states[rule.id] = State(rule: rule, seen: Set(matching.map(\.lastPathComponent)))
                continue
            }
            // Forgets files that have gone, so the same name can arrive again.
            state.seen.formIntersection(matching.map(\.lastPathComponent))

            var ready: [URL] = []
            for url in matching where !state.seen.contains(url.lastPathComponent) {
                let name = url.lastPathComponent
                let size = OutputFile.size(of: url)
                if size > 0, state.waiting[name] == size {
                    ready.append(url)
                    state.seen.insert(name)
                    state.waiting[name] = nil
                } else {
                    state.waiting[name] = size
                }
            }
            states[rule.id] = state

            for url in ready.sorted(by: { $0.path < $1.path }) {
                let batch = Batch(kind: rule.kind, urls: [url])
                let options = RunOptions(
                    outputFolder: rule.folder.appendingPathComponent(Self.outputName))
                if let recipe = recipes.first(where: { $0.id.uuidString == rule.action }) {
                    done.append((rule, await Engine.run(recipe, on: batch, options: options)))
                } else if let goal = Engine.goal(id: rule.action, for: batch)
                            ?? Engine.recipeSteps(for: rule.kind).first(where: { $0.id == rule.action }) {
                    done.append((rule, await Engine.run(goal, on: batch, options: options)))
                }
            }
        }
        return done
    }
}
