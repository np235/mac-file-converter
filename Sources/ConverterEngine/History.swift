import Foundation

/// Recently made or renamed files, so they can be found again or undone.
public struct HistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public struct Rename: Codable, Equatable, Sendable {
        public let from: URL
        public let to: URL
    }
    public let id: UUID
    public let date: Date
    public let title: String
    public var made: [URL]
    public var renames: [Rename]
}

@MainActor
public final class History: ObservableObject {
    @Published public private(set) var entries: [HistoryEntry] = []
    private let file: URL?
    private let limit = 50

    /// - Parameter file: where to remember the list. nil keeps it in memory only.
    public init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = saved
        }
    }

    /// - Returns: the new entry, or nil if no file was made.
    @discardableResult
    public func record(_ title: String, results: [FileResult], isRename: Bool = false) -> HistoryEntry? {
        let saved = results.filter { !$0.savedFiles.isEmpty }
        guard !saved.isEmpty else { return nil }
        let entry = HistoryEntry(
            id: UUID(), date: Date(), title: title,
            made: isRename ? [] : saved.flatMap(\.savedFiles),
            renames: isRename ? saved.map { .init(from: $0.input, to: $0.savedFiles[0]) } : [])
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(limit))
        persist()
        return entry
    }

    /// Moves new files to the Trash and puts old names back. Nothing is deleted for good.
    /// - Returns: a message if something couldn't be undone.
    @discardableResult
    public func undo(_ entry: HistoryEntry) -> String? {
        let files = FileManager.default
        var problems = 0
        for url in entry.made where files.fileExists(atPath: url.path) {
            do { try files.trashItem(at: url, resultingItemURL: nil) } catch { problems += 1 }
        }
        for rename in entry.renames.reversed() {
            // moveItem never overwrites.
            do { try files.moveItem(at: rename.to, to: rename.from) } catch { problems += 1 }
        }
        entries.removeAll { $0.id == entry.id }
        persist()
        return problems == 0 ? nil
            : "\(problems) file(s) couldn't be undone. They may have been moved or renamed since."
    }

    public func clear() {
        entries = []
        persist()
    }

    private func persist() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }
}
