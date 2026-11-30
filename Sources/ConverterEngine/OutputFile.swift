import Foundation

/// Saving rules: write to a temporary file first, then move it next to the
/// original under a free name. Existing files are never replaced.
public enum OutputFile {

    static func temporary(extension ext: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Converter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("output.\(ext)")
    }

    static func discard(_ temporary: URL) {
        try? FileManager.default.removeItem(at: temporary.deletingLastPathComponent())
    }

    public static func size(of url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }

    /// "Beach.jpg", then "Beach 2.jpg", "Beach 3.jpg" and so on.
    static func move(_ temporary: URL, into folder: URL, name: String, suffix: String?) throws -> URL {
        let base = suffix.map { "\(name) (\($0))" } ?? name
        for number in 1...9999 {
            let candidate = number == 1 ? base : "\(base) \(number)"
            let target = folder.appendingPathComponent(candidate)
                .appendingPathExtension(temporary.pathExtension)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            do {
                // moveItem refuses to overwrite, so originals are safe.
                try FileManager.default.moveItem(at: temporary, to: target)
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

    /// Makes a web page title usable as a file name.
    static func safeName(_ title: String?) -> String? {
        guard let title else { return nil }
        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
                .union(.newlines))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? nil : String(cleaned.prefix(80))
    }
}
