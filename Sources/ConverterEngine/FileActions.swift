import Foundation

/// Things to do with files as they are, without converting them. They work on
/// anything: folders, mixed piles and files Converter can't convert.
public enum FileAction: String, CaseIterable, Identifiable, Sendable {
    // In wheel order. The last one sits at the bottom of the wheel.
    case copyPath, terminal, airDrop, copy, move

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .airDrop: return "AirDrop"
        case .copy: return "Copy"
        case .move: return "Move"
        case .copyPath: return "Copy Path"
        case .terminal: return "Terminal"
        }
    }

    public var detail: String {
        switch self {
        case .airDrop: return "Send to someone nearby"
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

    /// The folder to open in Terminal: a dropped folder itself, otherwise the folder
    /// the files are in. For files in different places, the deepest folder they share.
    public static func terminalFolder(for urls: [URL]) -> URL? {
        let folders = urls.filter(\.isFileURL).map { url -> URL in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            // An app or other package opens where it sits, not inside it.
            let isFolder = values?.isDirectory == true && values?.isPackage != true
            return (isFolder ? url : url.deletingLastPathComponent()).standardizedFileURL
        }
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

    /// Moves files and folders into a folder. A name that is already taken there gets
    /// a number, so nothing is ever replaced. Each result's saved file is the new place.
    public static func move(_ urls: [URL], to folder: URL) -> [FileResult] {
        let files = FileManager.default
        let destination = folder.standardizedFileURL.resolvingSymlinksInPath()
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: destination.path, isDirectory: &isFolder), isFolder.boolValue else {
            return urls.map { FileResult(input: $0, outcome: .failed(
                ConversionError.missing(folder.lastPathComponent).localizedDescription)) }
        }
        return urls.map { url in
            let name = url.lastPathComponent
            guard url.isFileURL else {
                return FileResult(input: url, outcome: .skipped("Web addresses can't be moved."))
            }
            guard files.fileExists(atPath: url.path) else {
                return FileResult(input: url, outcome: .failed(ConversionError.missing(name).localizedDescription))
            }
            let source = url.standardizedFileURL.resolvingSymlinksInPath()
            if source.deletingLastPathComponent().path == destination.path {
                return FileResult(input: url, outcome: .skipped("“\(name)” is already in that folder."))
            }
            // A folder can't go inside itself.
            if destination.path == source.path || destination.path.hasPrefix(source.path + "/") {
                return FileResult(input: url, outcome: .failed("“\(name)” can't be moved into itself."))
            }
            do {
                let target = try moveFreely(url, into: destination)
                return FileResult(input: url, outcome: .saved([target]))
            } catch let error as ConversionError {
                return FileResult(input: url, outcome: .failed(error.localizedDescription))
            } catch {
                return FileResult(input: url, outcome: .failed(ConversionError.cannotWrite.localizedDescription))
            }
        }
    }

    /// "Name.ext", then "Name 2.ext" and so on. Folders keep their whole name.
    static func moveFreely(_ item: URL, into folder: URL) throws -> URL {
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
                // moveItem never replaces, so a file that appears at the last moment is safe.
                try FileManager.default.moveItem(at: item, to: target)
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
