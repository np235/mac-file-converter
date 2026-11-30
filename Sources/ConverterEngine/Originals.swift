import Foundation

extension Engine {

    /// The files that now have a new file made from them, so it makes sense to ask
    /// "keep or delete?". Nothing here changes any file.
    /// - Parameters:
    ///   - batch: what was asked for, needed when several files became one.
    ///   - combined: all of the batch went into the result.
    public static func originals(replacedBy results: [FileResult], batch: Batch? = nil,
                                 combined: Bool = false) -> [URL] {
        let files = FileManager.default
        let done = results.filter { result in
            !result.savedFiles.isEmpty
                && result.savedFiles.allSatisfy { OutputFile.size(of: $0) > 0 }
        }
        guard !done.isEmpty else { return [] }
        var candidates = done.map(\.input)
        if combined, done.count == results.count, let batch { candidates = batch.urls }
        // A new file is never offered as an original.
        var seen = Set(results.flatMap(\.savedFiles).map { $0.standardizedFileURL.path })
        return candidates.filter { url in
            url.isFileURL && files.fileExists(atPath: url.path)
                && seen.insert(url.standardizedFileURL.path).inserted
        }
    }

    /// Whether a recipe turns several files into one.
    public static func combinesFiles(_ recipe: Recipe) -> Bool {
        FileKind.allCases.contains { kind in
            recipeSteps(for: kind).contains {
                $0.operation.combinesAll && recipe.steps.contains($0.id)
            }
        }
    }
}
