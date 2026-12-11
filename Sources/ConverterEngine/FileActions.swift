import AppKit

/// Things to do with files as they are, without converting them. They work on
/// anything: folders, mixed piles and files Converter can't convert.
public enum FileAction: String, CaseIterable, Identifiable, Sendable {
    // In wheel order. The last one sits at the bottom of the wheel.
    case copyPath, terminal, airDrop, cut, copy, move

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .airDrop: return "AirDrop"
        case .cut: return "Cut"
        case .copy: return "Copy"
        case .move: return "Move"
        case .copyPath: return "Copy Path"
        case .terminal: return "Terminal"
        }
    }

    public var detail: String {
        switch self {
        case .airDrop: return "Send to someone nearby"
        case .cut: return "Then ⌘V where you want it"
        case .copy: return "Ready to paste in Finder"
        case .move: return "Choose a folder to move them to"
        case .copyPath: return "Full paths as text, one per line"
        case .terminal: return "Open the folder in Terminal"
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .airDrop: return "antenna.radiowaves.left.and.right"
        case .cut: return "scissors"
        case .copy: return "doc.on.doc"
        case .move: return "folder"
        case .copyPath: return "text.alignleft"
        case .terminal: return "terminal"
        }
    }
}

public enum FileActions {

    /// Full paths, one per line, in the order given. Web addresses are kept as they are.
    public static func pathText(_ urls: [URL]) -> String {
        urls.map { $0.isFileURL ? $0.path : $0.absoluteString }.joined(separator: "\n")
    }

    /// A folder itself, otherwise the folder the file is in. An app or other
    /// package counts as a file: it opens where it sits, not inside it.
    private static func folder(of url: URL) -> URL {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let isFolder = values?.isDirectory == true && values?.isPackage != true
        return (isFolder ? url : url.deletingLastPathComponent()).standardizedFileURL
    }

    /// The folder to open in Terminal: a dropped folder itself, otherwise the folder
    /// the files are in. For files in different places, the deepest folder they share.
    public static func terminalFolder(for urls: [URL]) -> URL? {
        let folders = urls.filter(\.isFileURL).map(folder(of:))
        guard var shared = folders.first?.pathComponents else { return nil }
        for folder in folders.dropFirst() {
            let parts = folder.pathComponents
            var count = 0
            while count < min(shared.count, parts.count) && shared[count] == parts[count] { count += 1 }
            shared = Array(shared.prefix(count))
        }
        guard !shared.isEmpty else { return URL(fileURLWithPath: "/") }
        return URL(fileURLWithPath: NSString.path(withComponents: shared), isDirectory: true)
    }

    /// Where Paste puts things: the dropped folder, or the folder the dropped files
    /// are in. nil if that would be more than one place, rather than guessing.
    public static func pasteFolder(for urls: [URL]) -> URL? {
        let folders = urls.filter(\.isFileURL).map(folder(of:))
        return Set(folders.map(\.path)).count == 1 ? folders[0] : nil
    }

    /// Moves files and folders into a folder. A name that is already taken there gets
    /// a number, so nothing is ever replaced. Each result's saved file is the new place.
    public static func move(_ urls: [URL], to folder: URL) -> [FileResult] {
        transfer(urls, to: folder, moving: true)
    }

    /// The same, but the originals stay where they are.
    public static func copy(_ urls: [URL], to folder: URL) -> [FileResult] {
        transfer(urls, to: folder, moving: false)
    }

    /// Pastes the clipboard into a folder. Cut files are moved, copied files are
    /// copied, and a copied picture or text becomes a new file. Nothing is replaced.
    public static func paste(_ content: Clipboard.Content, into folder: URL) -> [FileResult] {
        switch content {
        case .files(let urls, let cut): return transfer(urls, to: folder, moving: cut)
        case .picture(let data): return [save(data, as: "Pasted picture", "png", in: folder)]
        case .text(let text): return [save(Data(text.utf8), as: "Pasted text", "txt", in: folder)]
        case .nothing: return []
        }
    }

    private static func transfer(_ urls: [URL], to folder: URL, moving: Bool) -> [FileResult] {
        let files = FileManager.default
        let destination = folder.standardizedFileURL.resolvingSymlinksInPath()
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: destination.path, isDirectory: &isFolder), isFolder.boolValue else {
            return urls.map { FileResult(input: $0, outcome: .failed(
                ConversionError.missing(folder.lastPathComponent).localizedDescription)) }
        }
        let verb = moving ? "moved" : "copied"
        return urls.map { url in
            let name = url.lastPathComponent
            guard url.isFileURL else {
                return FileResult(input: url, outcome: .skipped("Web addresses can't be \(verb)."))
            }
            guard files.fileExists(atPath: url.path) else {
                return FileResult(input: url, outcome: .failed(ConversionError.missing(name).localizedDescription))
            }
            let source = url.standardizedFileURL.resolvingSymlinksInPath()
            if moving && source.deletingLastPathComponent().path == destination.path {
                return FileResult(input: url, outcome: .skipped("“\(name)” is already in that folder."))
            }
            // A folder can't go inside itself.
            if destination.path == source.path || destination.path.hasPrefix(source.path + "/") {
                return FileResult(input: url, outcome: .failed("“\(name)” can't be \(verb) into itself."))
            }
            return attempt(url) {
                try place(url, into: destination) { target in
                    // Neither of these ever replaces, so a file that appears at the last moment is safe.
                    if moving {
                        try files.moveItem(at: url, to: target)
                        return
                    }
                    do {
                        try files.copyItem(at: url, to: target)
                    } catch CocoaError.fileWriteFileExists {
                        throw CocoaError(.fileWriteFileExists)
                    } catch {
                        // Don't leave half a copy behind.
                        try? files.removeItem(at: target)
                        throw error
                    }
                }
            }
        }
    }

    private static func save(_ data: Data, as name: String, _ ext: String, in folder: URL) -> FileResult {
        let wanted = folder.appendingPathComponent("\(name).\(ext)")
        return attempt(wanted) {
            try place(wanted, into: folder) { target in
                try data.write(to: target, options: .withoutOverwriting)
            }
        }
    }

    private static func attempt(_ input: URL, _ work: () throws -> URL) -> FileResult {
        do {
            return FileResult(input: input, outcome: .saved([try work()]))
        } catch let error as ConversionError {
            return FileResult(input: input, outcome: .failed(error.localizedDescription))
        } catch {
            return FileResult(input: input, outcome: .failed(ConversionError.cannotWrite.localizedDescription))
        }
    }

    /// Finds a free name, "Name.ext", then "Name 2.ext" and so on, and writes there.
    /// Folders keep their whole name.
    private static func place(_ item: URL, into folder: URL, write: (URL) throws -> Void) throws -> URL {
        let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let plainFolder = values?.isDirectory == true && values?.isPackage != true
        let ext = plainFolder ? "" : item.pathExtension
        let base = plainFolder ? item.lastPathComponent : item.deletingPathExtension().lastPathComponent
        for number in 1...9999 {
            var name = number == 1 ? base : "\(base) \(number)"
            if !ext.isEmpty { name += "." + ext }
            let target = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            do {
                try write(target)
                return target
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch CocoaError.fileWriteNoPermission, CocoaError.fileWriteVolumeReadOnly {
                throw ConversionError.readOnlyFolder
            }
        }
        throw ConversionError.cannotWrite
    }
}

/// Cutting files, and reading what is waiting to be pasted.
public enum Clipboard {
    /// Marks files that were cut, not copied. It lives on the clipboard itself, so
    /// copying anything else forgets the cut: an old cut can't move a file by surprise.
    static let cutMark = NSPasteboard.PasteboardType("local.converter.cut")

    public enum Content: Sendable {
        case files([URL], cut: Bool)
        case picture(Data)
        case text(String)
        case nothing
    }

    /// Files are cut and waiting to be pasted.
    public static func hasCut(on board: NSPasteboard) -> Bool {
        board.types?.contains(cutMark) == true
    }

    /// ⌘V with nothing else held: the key press that should move cut files.
    public static func isPlainPaste(_ key: String?, _ flags: CGEventFlags) -> Bool {
        isCommand("v", key, flags)
    }

    /// ⌘X with nothing else held: the key press that cuts the selected files.
    public static func isPlainCut(_ key: String?, _ flags: CGEventFlags) -> Bool {
        isCommand("x", key, flags)
    }

    private static func isCommand(_ letter: String, _ key: String?, _ flags: CGEventFlags) -> Bool {
        key?.lowercased() == letter && flags.contains(.maskCommand)
            && flags.isDisjoint(with: [.maskAlternate, .maskShift, .maskControl])
    }

    /// Finder's menu entry that moves instead of pasting: "Paste Item" gives
    /// "Move Item Here". nil for anything else. English only.
    public static func moveTitle(forPaste title: String) -> String? {
        let parts = title.split(separator: " ")
        guard parts.first == "Paste", parts.last == "Item" || parts.last == "Items" else { return nil }
        return "Move \(parts.dropFirst().joined(separator: " ")) Here"
    }

    /// Puts files on the clipboard, marked to be moved by Paste. Nothing moves yet.
    public static func cut(_ urls: [URL], on board: NSPasteboard) {
        board.clearContents()
        board.writeObjects(urls.map { url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            item.setData(Data([1]), forType: cutMark)
            return item
        })
    }

    public static func content(of board: NSPasteboard) -> Content {
        let found = board.readObjects(forClasses: [NSURL.self],
                                      options: [.urlReadingFileURLsOnly: true]) as? [NSURL] ?? []
        let files = found.compactMap { $0.filePathURL }
        if !files.isEmpty { return .files(files, cut: board.types?.contains(cutMark) == true) }
        let text = board.string(forType: .string) ?? ""
        // A picture copied from the web often brings its address along as text. Word
        // processors do the opposite: they bring a picture of the words.
        let isAddress = text.hasPrefix("http") && !text.contains(where: \.isWhitespace)
        if text.isEmpty || isAddress, let data = picture(on: board) { return .picture(data) }
        return text.isEmpty ? .nothing : .text(text)
    }

    private static func picture(on board: NSPasteboard) -> Data? {
        if let png = board.data(forType: .png) { return png }
        guard let tiff = board.data(forType: .tiff), let image = NSBitmapImageRep(data: tiff) else { return nil }
        return image.representation(using: .png, properties: [:])
    }
}
