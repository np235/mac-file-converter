import Foundation

/// One job the app can do besides changing file type, such as "make it smaller".
/// Its tools are the ways of doing that job.
public struct ToolGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    /// SF Symbol name.
    public let symbol: String
    public let tools: [Goal]
    /// Photos can also choose their own size and quality.
    public var hasCustom = false

    /// With only one way to do it, pressing the row does it.
    public var runsStraightAway: Bool { tools.count == 1 && !hasCustom }
}

extension Engine {

    /// The jobs on offer, each listed once. Changing file type is separate: see `formatChoices`.
    public static func toolGroups(for batch: Batch) -> [ToolGroup] {
        let all = goals(for: batch)
        let several = batch.urls.count > 1
        var groups: [ToolGroup] = []

        /// Adds a group from existing buttons. Ones that don't apply are left out.
        func add(_ id: String, _ title: String, _ detail: String, _ symbol: String,
                 _ pairs: [(String, String)], custom: Bool = false) {
            let tools = pairs.compactMap { goalID, name in
                all.first { $0.id == goalID }?.titled(name)
            }
            if !tools.isEmpty {
                groups.append(ToolGroup(id: id, title: title, detail: detail, symbol: symbol,
                                        tools: tools, hasCustom: custom))
            }
        }
        let smaller = ("shrink", "Make it smaller", "arrow.down.right.and.arrow.up.left")
        func shrink(_ pairs: [(String, String)], custom: Bool = false) {
            add(smaller.0, smaller.1, "For email, messages or a size limit", smaller.2, pairs, custom: custom)
        }
        /// One privacy button: the editor for a single file, straight cleaning for several.
        func safe(editor: String?, plain: String) {
            let canEdit = editor != nil && !several
            add("safe", "Safe to share",
                canEdit ? "Remove hidden details, black out or blur" : "Removes hidden details",
                "lock.shield", [(canEdit ? editor! : plain, "Safe to share")])
        }
        func rename() {
            add("rename", "Name it for me", "Suggests a name from what's inside",
                "character.cursor.ibeam", [("rename", "Name it for me")])
        }

        switch batch.kind {
        case .image:
            shrink([("email", "Email size"), ("small", "Smallest"), ("target", "Pick a size")], custom: true)
            add("combine", "Combine", "All the photos in one file", "square.stack",
                [("one-pdf", "One PDF"), ("scan-one", "One searchable PDF")])
            add("read", "Read the words", "For photos of letters and receipts", "doc.viewfinder",
                [("scan", "Searchable PDF")])
            add("edit", "Crop and rotate", "Turn it or cut it to shape", "crop.rotate",
                [("rotate-left", "Turn left"), ("rotate-right", "Turn right"), ("square", "Square"),
                 ("wide", "Widescreen"), ("crop", "Free crop")])
            safe(editor: "redact", plain: "safe")
            rename()
        case .pdf:
            shrink([("pdf-email", "Email size"), ("pdf-small", "Smallest"), ("target", "Pick a size")])
            add("combine", "Combine", "Join them in the order shown", "square.stack",
                [("merge", "Join into one PDF")])
            add("read", "Make it searchable", "Lets you select words in scans",
                "doc.text.magnifyingglass", [("searchable", "Searchable PDF")])
            add("pages", "Pages", "Keep some pages, or split them up", "doc.on.doc",
                [("pages", "Pull out pages"), ("split", "Split every page")])
            add("edit", "Rotate and unlock", "Turn pages or remove a password", "rotate.right",
                [("rotate-left", "Turn left"), ("rotate-right", "Turn right"),
                 ("unlock", "Remove password")])
            safe(editor: "redact", plain: "pdf-safe")
            rename()
        case .video:
            shrink([("video-email", "Email size"), ("video-social", "1080p"), ("video-smaller", "720p"),
                    ("video-archive", "Same size, newer format"), ("target", "Pick a size")])
            add("combine", "Combine", "Join them in the order shown", "square.stack",
                [("join", "Join into one video")])
            add("edit", "Crop and rotate", "Turn it or cut it to shape", "crop.rotate",
                [("rotate-left", "Turn left"), ("rotate-right", "Turn right"), ("square", "Square"),
                 ("wide", "Widescreen"), ("tall", "Upright")])
            safe(editor: nil, plain: "video-safe")
        case .audio:
            shrink([("audio-small", "Smaller"), ("target", "Pick a size")])
            add("combine", "Combine", "Join them in the order shown", "square.stack",
                [("join", "Join into one")])
            safe(editor: nil, plain: "audio-safe")
        case .text, .document:
            add("combine", "Combine", "All of them in one PDF", "square.stack",
                [("doc-one", "One PDF")])
            rename()
        case .spreadsheet, .webPage:
            break
        }
        return groups
    }

    /// The name of a saved recipe or watched-folder step.
    public static func stepTitle(_ id: String, kind: FileKind) -> String {
        // A step may belong to the file type an earlier step produced.
        let kinds = [kind] + FileKind.allCases
        if let found = kinds.lazy.compactMap({ recipeSteps(for: $0).first { $0.id == id } }).first {
            return found.title
        }
        // Saved before the buttons were tidied up.
        return kinds.lazy.compactMap { goals(for: sampleBatch($0)).first { $0.id == id } }
            .first?.title ?? id
    }

    /// Two stand-in files, for listing what can be done with a kind of file.
    static func sampleBatch(_ kind: FileKind, count: Int = 2) -> Batch {
        // Endings that no "change type" choice produces, so none is left out.
        let endings: [FileKind: (String, String)] = [
            .image: ("bmp", "bmp"), .pdf: ("pdf", "pdf"), .video: ("mkv", "mkv"),
            .audio: ("aac", "aac"), .text: ("txt", "md"), .document: ("odt", "odt"),
            .spreadsheet: ("csv", "tsv"), .webPage: ("html", "html"),
        ]
        let (first, second) = endings[kind]!
        let urls = [URL(fileURLWithPath: "/tmp/a.\(first)"), URL(fileURLWithPath: "/tmp/b.\(second)")]
        return Batch(kind: kind, urls: Array(urls.prefix(count)))
    }
}
