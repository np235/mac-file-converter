import Foundation

/// A chain of buttons run as one, such as "turn, then email size".
public struct Recipe: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: FileKind
    public var steps: [String]   // goal ids, in order

    public init(id: UUID = UUID(), name: String, kind: FileKind, steps: [String]) {
        self.id = id
        self.name = name
        self.kind = kind
        self.steps = steps
    }
}

extension Engine {

    /// What can be a recipe step: the same choices the app shows, minus any that
    /// stop to ask a question.
    public static func recipeSteps(for kind: FileKind) -> [Goal] {
        var seen = Set<String>()
        var steps: [Goal] = []
        // One file and two, so that single-file and "combine" choices are both listed.
        for count in [2, 1] {
            let batch = sampleBatch(kind, count: count)
            steps += formatChoices(for: batch).map { $0.titled("Convert to \($0.title)") }
            steps += toolGroups(for: batch).flatMap { group in
                group.tools.map { tool in
                    group.tools.count == 1 && !group.hasCustom
                        ? tool : tool.titled("\(group.title): \(tool.title)")
                }
            }
        }
        return steps.filter { $0.interaction == .none && seen.insert($0.id).inserted }
    }

    /// Runs each step on the result of the one before. Only the final files are kept.
    @MainActor
    public static func run(_ recipe: Recipe, on batch: Batch, options: RunOptions = RunOptions(),
                           progress: ((Int) -> Void)? = nil) async -> [FileResult] {
        guard let work = try? OutputFile.workFolder() else {
            return [FileResult(input: batch.urls[0], outcome: .failed(
                ConversionError.cannotWrite.localizedDescription))]
        }
        defer { OutputFile.discard(work) }

        struct Item { let original: URL; var current: URL }
        var items = batch.urls.map { Item(original: $0, current: $0) }
        var failures: [FileResult] = []

        for (number, id) in recipe.steps.enumerated() {
            if Task.isCancelled { return [] }
            progress?(number)
            var next: [Item] = []
            // Files may have changed kind in an earlier step.
            let groups = Dictionary(grouping: items) { (try? kind(of: $0.current)) }
            for item in items where (try? kind(of: item.current)) == nil { next.append(item) }
            for (found, group) in groups {
                guard let found else { continue }
                let current = Batch(kind: found, urls: group.map(\.current))
                guard let goal = goal(id: id, for: current)
                        ?? recipeSteps(for: found).first(where: { $0.id == id }) else {
                    failures += group.map { FileResult(input: $0.original, outcome: .failed(
                        "Step \(number + 1) of this recipe doesn't work on this kind of file.")) }
                    continue
                }
                var step = options
                step.outputFolder = work.appendingPathComponent("\(number)-\(found.rawValue)")
                let results = await run(goal, on: current, options: step)
                if goal.operation.combinesAll {
                    if let made = results.first?.savedFiles.first {
                        next.append(Item(original: group[0].original, current: made))
                    } else if let result = results.first {
                        failures.append(FileResult(input: group[0].original, outcome: result.outcome))
                    }
                    continue
                }
                for (item, result) in zip(group, results) {
                    switch result.outcome {
                    case .saved(let urls, _):
                        next.append(Item(original: item.original, current: urls[0]))
                    case .skipped:
                        next.append(item)
                    default:
                        failures.append(FileResult(input: item.original, outcome: result.outcome))
                    }
                }
            }
            if Task.isCancelled { return [] }
            // Keeps the files in their first order.
            items = next.sorted {
                (batch.urls.firstIndex(of: $0.original) ?? 0) < (batch.urls.firstIndex(of: $1.original) ?? 0)
            }
        }

        var results: [FileResult] = []
        for item in items {
            if item.current == item.original {
                results.append(FileResult(input: item.original, outcome: .skipped("There was nothing to change.")))
                continue
            }
            let folder = options.outputFolder
                ?? (item.original.isFileURL ? item.original.deletingLastPathComponent()
                    : options.webOutputFolder
                        ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
            let base = item.original.isFileURL
                ? item.original.deletingPathExtension().lastPathComponent
                : item.current.deletingPathExtension().lastPathComponent
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let name = OutputFile.safeName("\(base) (\(recipe.name))") ?? base
                let saved = try OutputFile.move(item.current, into: folder, name: name)
                results.append(FileResult(input: item.original, outcome: .saved([saved])))
            } catch {
                results.append(FileResult(input: item.original, outcome: .failed(error.localizedDescription)))
            }
        }
        return results + failures
    }
}
