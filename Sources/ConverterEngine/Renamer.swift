import Foundation
import ImageIO
import PDFKit

/// A suggested new name for a file, without its extension.
public struct NameSuggestion: Identifiable, Equatable, Sendable {
    public let url: URL
    public var name: String
    public var id: URL { url }

    public init(url: URL, name: String) {
        self.url = url
        self.name = name
    }
}

/// Suggests file names such as "Woolworths 2026-10-12" from what's in the file.
public enum Renamer {

    public static func suggest(for url: URL, kind: FileKind, password: String? = nil) -> NameSuggestion {
        let current = url.deletingPathExtension().lastPathComponent
        var lines: [TextLine] = []
        var taken: Date?

        switch kind {
        case .image:
            if let image = try? ImageConverter.load(url, maxPixelSize: 2400) {
                lines = (try? OCR.lines(in: image)) ?? []
            }
            taken = photoDate(url)
        case .pdf:
            if let document = try? PDFTools.open(url, password: password),
               let page = document.page(at: 0) {
                lines = PDFTools.existingText(page).sorted { $0.box.midY > $1.box.midY }
                if lines.isEmpty, let image = try? PDFTools.render(page, dpi: 150) {
                    lines = (try? OCR.lines(in: image)) ?? []
                }
            }
        case .text, .document:
            if let text = try? TextTools.read(url).string {
                lines = text.split(separator: "\n").prefix(30).enumerated().map { index, line in
                    TextLine(text: String(line),
                             box: CGRect(x: 0, y: 1 - Double(index + 1) * 0.03, width: 1, height: 0.02))
                }
            }
        default:
            break
        }

        let name = compose(lines: lines, fallbackDate: taken) ?? current
        return NameSuggestion(url: url, name: name)
    }

    static func compose(lines: [TextLine], fallbackDate: Date?) -> String? {
        let date = lines.lazy.compactMap { findDate(in: $0.text) }.first
        if let title = title(from: lines) {
            return OutputFile.safeName([title, date].compactMap { $0 }.joined(separator: " "))
        }
        if let date { return "Document \(date)" }
        if let fallbackDate { return "Photo \(format(fallbackDate))" }
        return nil
    }

    /// The biggest text near the top is usually the title or shop name.
    private static func title(from lines: [TextLine]) -> String? {
        let boring = ["tax invoice", "invoice", "receipt", "page", "copy", "customer copy",
                      "welcome", "thank you", "www", "http"]
        let candidates = lines.filter { line in
            let text = line.text.trimmingCharacters(in: .whitespaces)
            let letters = text.filter(\.isLetter).count
            return letters >= 3 && letters * 2 >= text.filter { !$0.isWhitespace }.count
                && text.count <= 60 && line.box.midY > 0.5
                && !boring.contains { text.lowercased() == $0 || text.lowercased().hasPrefix($0 + " ") }
        }
        // Falls back to a heading like "Invoice" when it is all there is.
        let pool = candidates.isEmpty
            ? lines.filter { $0.text.filter(\.isLetter).count >= 3 } : candidates
        guard let best = pool.max(by: { score($0) < score($1) }) else { return nil }
        var words = best.text.split(separator: " ").prefix(6).joined(separator: " ")
        // "WOOLWORTHS" reads better as "Woolworths".
        if words == words.uppercased() { words = words.capitalized }
        return words.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
    }

    private static func score(_ line: TextLine) -> Double {
        Double(line.box.height) * (0.6 + 0.4 * Double(line.box.midY))
    }

    /// Finds the first date and returns it as yyyy-MM-dd. Day comes before month.
    static func findDate(in text: String) -> String? {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        let month = "(" + months.joined(separator: "|") + ")[a-z]*"
        // pattern, and the group numbers holding year, month, day
        let patterns: [(String, Int, Int, Int)] = [
            (#"\b(20\d\d)[-/.](\d{1,2})[-/.](\d{1,2})\b"#, 1, 2, 3),
            (#"\b(\d{1,2})[-/.](\d{1,2})[-/.](20\d\d|\d\d)\b"#, 3, 2, 1),
            (#"\b(\d{1,2})(?:st|nd|rd|th)?[ -]"# + month + #",?[ -](20\d\d|\d\d)\b"#, 3, 2, 1),
            (#"\b"# + month + #" (\d{1,2})(?:st|nd|rd|th)?,? (20\d\d)\b"#, 3, 1, 2),
        ]
        for (pattern, y, m, d) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            else { continue }
            func group(_ i: Int) -> String {
                Range(match.range(at: i), in: text).map { String(text[$0]).lowercased() } ?? ""
            }
            var year = Int(group(y)) ?? 0
            if year < 100 { year += 2000 }
            let monthNumber = Int(group(m))
                ?? (months.firstIndex(of: String(group(m).prefix(3))).map { $0 + 1 } ?? 0)
            let day = Int(group(d)) ?? 0
            if (1...12).contains(monthNumber), (1...31).contains(day) {
                return String(format: "%04d-%02d-%02d", year, monthNumber, day)
            }
        }
        return nil
    }

    private static func photoDate(_ url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return reader.date(from: text)
    }

    private static func format(_ date: Date) -> String {
        let writer = DateFormatter()
        writer.locale = Locale(identifier: "en_US_POSIX")
        writer.dateFormat = "yyyy-MM-dd"
        return writer.string(from: date)
    }

    // MARK: - Applying

    /// Renames files in place. A name that is taken gets a number. Nothing is replaced.
    public static func apply(_ suggestions: [NameSuggestion]) -> [FileResult] {
        suggestions.map { suggestion in
            let url = suggestion.url
            let current = url.deletingPathExtension().lastPathComponent
            // Compared before tidying, so an untouched name is never shortened.
            guard suggestion.name != current,
                  let name = OutputFile.safeName(suggestion.name), name != current else {
                return FileResult(input: url, outcome: .skipped("The name stayed the same."))
            }
            // Moving into a temporary name first lets OutputFile pick a free one.
            let folder = url.deletingLastPathComponent()
            let holding = folder.appendingPathComponent(".renaming-\(UUID().uuidString)")
                .appendingPathExtension(url.pathExtension)
            do {
                try FileManager.default.moveItem(at: url, to: holding)
                do {
                    let target = try OutputFile.move(holding, into: folder, name: name)
                    return FileResult(input: url, outcome: .saved([target]))
                } catch {
                    try? FileManager.default.moveItem(at: holding, to: url)
                    throw error
                }
            } catch {
                return FileResult(input: url, outcome: .failed(
                    (error as? ConversionError)?.errorDescription
                        ?? ConversionError.readOnlyFolder.errorDescription!))
            }
        }
    }
}
