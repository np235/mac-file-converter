import Foundation

/// Saving rules: write to a temporary folder first, then move next to the
/// original under a free name. Existing files are never replaced.
public enum OutputFile {

    /// A new empty temporary folder.
    static func workFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Converter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func discard(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Size in bytes of a file, or of everything inside a folder.
    public static func size(of url: URL) -> Int {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if isDirectory.boolValue {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil)) ?? []
            return children.reduce(0) { $0 + size(of: $1) }
        }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }

    /// Moves a file or folder to "Name.ext", then "Name 2.ext", "Name 3.ext" and so on.
    static func move(_ item: URL, into folder: URL, name: String) throws -> URL {
        let ext = item.pathExtension
        // Leaves room for the number and extension.
        let fitted = shortened(name, to: 245 - ext.utf8.count)
        for number in 1...9999 {
            let candidate = number == 1 ? fitted : "\(fitted) \(number)"
            var target = folder.appendingPathComponent(candidate)
            if !ext.isEmpty { target.appendPathExtension(ext) }
            if FileManager.default.fileExists(atPath: target.path) { continue }
            do {
                // moveItem refuses to overwrite, so existing files are safe.
                try FileManager.default.moveItem(at: item, to: target)
                return target
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch CocoaError.fileWriteNoPermission, CocoaError.fileWriteVolumeReadOnly {
                throw ConversionError.readOnlyFolder
            } catch {
                throw ConversionError.cannotWrite
            }
        }
        throw ConversionError.cannotWrite
    }

    /// Mac file names stop at 255 bytes. Cuts the middle, keeping an ending such as " (email)".
    static func shortened(_ name: String, to limit: Int = 200) -> String {
        guard name.decomposedStringWithCanonicalMapping.utf8.count > limit else { return name }
        var ending = ""
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards),
           name.distance(from: open.lowerBound, to: name.endIndex) <= 40 {
            ending = String(name[open.lowerBound...])
        }
        var start = String(name.dropLast(ending.count))
        while !start.isEmpty && (start + ending).decomposedStringWithCanonicalMapping.utf8.count > limit {
            start.removeLast()
        }
        return start + ending
    }

    /// Makes text usable as a file name.
    public static func safeName(_ title: String?) -> String? {
        guard let title else { return nil }
        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
                .union(.newlines))
            .joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? nil : String(cleaned.prefix(80))
    }
}
