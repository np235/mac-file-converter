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
    /// Originals the user chose to delete: where each was, and where it is in the Trash.
    public var binned: [Rename]?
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

    /// Moves originals to the Trash, and remembers them so Undo can bring them back.
    /// Nothing is deleted for good.
    /// - Returns: a message if something couldn't be moved.
    @discardableResult
    public func bin(_ originals: [URL], for entry: HistoryEntry?) -> String? {
        var moved: [HistoryEntry.Rename] = []
        var problems = 0
        for url in originals {
            var trashed: NSURL?
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
                if let trashed = trashed as URL? { moved.append(.init(from: url, to: trashed)) }
            } catch {
                problems += 1
            }
        }
        if let index = entries.firstIndex(where: { $0.id == entry?.id }) {
            entries[index].binned = (entries[index].binned ?? []) + moved
            persist()
        }
        return problems == 0 ? nil
            : "\(problems) original file(s) couldn't be moved to the Trash, so they were left where they are."
    }

    /// Brings deleted originals back, moves new files to the Trash and puts old
    /// names back. Nothing is deleted for good.
    /// - Returns: a message if something couldn't be undone.
    @discardableResult
    public func undo(_ entry: HistoryEntry) -> String? {
        // The remembered copy knows about anything deleted since the caller got theirs.
        let entry = entries.first { $0.id == entry.id } ?? entry
        let files = FileManager.default
        var lost = 0
        for original in entry.binned ?? [] {
            do { try files.moveItem(at: original.to, to: original.from) } catch { lost += 1 }
        }
        // Without the original, the new file may be the only copy left, so it stays.
        if lost > 0 {
            entries.removeAll { $0.id == entry.id }
            persist()
            return "\(lost) original file(s) couldn't be brought back from the Trash, so I kept the new files."
        }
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
