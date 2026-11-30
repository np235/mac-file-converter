import CoreGraphics
import Foundation
import PDFKit

/// PDF work using Apple's PDFKit.
enum PDFTools {

    static func open(_ url: URL, password: String?) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw ConversionError.unreadable(url.lastPathComponent)
        }
        if document.isLocked {
            guard let password, !password.isEmpty else {
                throw ConversionError.passwordNeeded(url.lastPathComponent)
            }
            guard document.unlock(withPassword: password) else { throw ConversionError.wrongPassword }
        }
        guard document.pageCount > 0 else { throw ConversionError.unreadable(url.lastPathComponent) }
        return document
    }

    /// The page's size as seen on screen (after any rotation).
    static func displaySize(_ page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    /// Draws a page, including notes and filled-in boxes, into a picture.
    static func render(_ page: PDFPage, dpi: CGFloat) throws -> CGImage {
        let size = displaySize(page)
        // Limits memory use on poster-sized pages.
        let scale = min(dpi / 72, 6000 / max(size.width, size.height))
        let canvas = try ImageConverter.bitmap(
            width: max(1, Int(size.width * scale)), height: max(1, Int(size.height * scale)),
            opaque: true)
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        canvas.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: canvas)
        guard let image = canvas.makeImage() else { throw ConversionError.cannotWrite }
        return image
    }

    /// The words already stored in a page, with their positions.
    static func existingText(_ page: PDFPage) -> [TextLine] {
        let box = page.bounds(for: .cropBox)
        guard let all = page.selection(for: box) else { return [] }
        return all.selectionsByLine().compactMap { line in
            guard let text = line.string, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                return nil
            }
            let r = line.bounds(for: page)
            // Page coordinates to on-screen fractions, allowing for rotation.
            let x = (r.minX - box.minX) / box.width, y = (r.minY - box.minY) / box.height
            let w = r.width / box.width, h = r.height / box.height
            let shown: CGRect
            switch ((page.rotation % 360) + 360) % 360 {
            case 90: shown = CGRect(x: y, y: 1 - x - w, width: h, height: w)
            case 180: shown = CGRect(x: 1 - x - w, y: 1 - y - h, width: w, height: h)
            case 270: shown = CGRect(x: 1 - y - h, y: x, width: h, height: w)
            default: shown = CGRect(x: x, y: y, width: w, height: h)
            }
            return TextLine(text: text, box: shown)
        }
    }

    // MARK: - Combine, split, pick pages

    static func merge(_ inputs: [URL], password: String?, to output: URL) throws {
        let result = PDFDocument()
        // Pages stay linked to their document, so keep them all open until saved.
        var sources: [PDFDocument] = []
        for input in inputs {
            try Task.checkCancellation()
            let source = try open(input, password: password)
            sources.append(source)
            for index in 0..<source.pageCount {
                if let page = source.page(at: index)?.copy() as? PDFPage {
                    result.insert(page, at: result.pageCount)
                }
            }
        }
        try save(result, to: output)
        withExtendedLifetime(sources) {}
    }

    static func save(_ document: PDFDocument, to output: URL) throws {
        guard document.pageCount > 0, document.write(to: output) else {
            throw ConversionError.cannotWrite
        }
    }

    /// Writes the chosen pages (counting from 0) into one new PDF.
    static func write(_ pages: [Int], of document: PDFDocument, to output: URL) throws {
        let result = PDFDocument()
        for index in pages {
            if let page = document.page(at: index)?.copy() as? PDFPage {
                result.insert(page, at: result.pageCount)
            }
        }
        try save(result, to: output)
    }

    /// Reads "1-3, 5" into page positions counting from 0.
    static func parseRange(_ text: String, pageCount: Int) throws -> [Int] {
        var pages: [Int] = []
        let cleaned = text.replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: " to ", with: "-")
        for part in cleaned.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let ends = part.split(separator: "-", omittingEmptySubsequences: false)
                .map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard ends.count <= 2, let first = ends.first ?? nil, let last = ends.last ?? nil,
                  first >= 1, last >= first, last <= pageCount else {
                throw ConversionError.badPageRange(pageCount)
            }
            pages.append(contentsOf: (first - 1)...(last - 1))
        }
        guard !pages.isEmpty else { throw ConversionError.badPageRange(pageCount) }
        return pages
    }

    // MARK: - Rewriting pages

    /// Redraws every page into a fresh file. Hidden details, notes' pop-ups,
    /// attachments and passwords don't come along. Text stays selectable.
    static func rewrite(_ document: PDFDocument, to output: URL) throws {
        let writer = try PDFWriter(output)
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            writer.addPage(displaySize(page)) { context, _ in
                page.draw(with: .cropBox, to: context)
            }
        }
        try writer.finish()
    }

    /// Turns each page into a picture at the given resolution, keeping the words selectable.
    static func flatten(_ document: PDFDocument, dpi: CGFloat, quality: Double,
                        to output: URL) throws {
        let writer = try PDFWriter(output)
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            try autoreleasepool {
                let size = displaySize(page)
                try writer.addPage(size, image: render(page, dpi: dpi),
                                   in: CGRect(origin: .zero, size: size),
                                   quality: quality, text: existingText(page))
            }
        }
        try writer.finish()
    }

    /// Makes a smaller copy. Tries gentle compression first.
    /// - Returns: false if it couldn't be made meaningfully smaller.
    static func shrink(_ input: URL, document: PDFDocument, strong: Bool, to output: URL) throws -> Bool {
        let original = OutputFile.size(of: input)
        let goodEnough = Int(Double(original) * (strong ? 0.5 : 0.7))
        var best: Int?

        // 1. Let PDFKit recompress the pictures. Keeps text sharp.
        if #available(macOS 13.4, *), !strong {
            let options: [PDFDocumentWriteOption: Any] = [
                .saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true,
            ]
            if document.write(to: output, withOptions: options) {
                let size = OutputFile.size(of: output)
                if size <= goodEnough { return true }
                best = size
            }
        }
        // 2. Redraw pages as pictures.
        let candidate = output.deletingLastPathComponent().appendingPathComponent("candidate.pdf")
        defer { try? FileManager.default.removeItem(at: candidate) }
        try flatten(document, dpi: strong ? 90 : 130, quality: strong ? 0.45 : 0.65, to: candidate)
        if OutputFile.size(of: candidate) < best ?? Int.max {
            try? FileManager.default.removeItem(at: output)
            try FileManager.default.moveItem(at: candidate, to: output)
            best = OutputFile.size(of: output)
        }
        return Double(best ?? original) <= Double(original) * 0.9
    }

    static func fit(_ document: PDFDocument, under bytes: Int, to output: URL) throws {
        let steps: [(CGFloat, Double)] = [
            (200, 0.8), (160, 0.7), (130, 0.6), (110, 0.5), (90, 0.4), (72, 0.35), (55, 0.25),
        ]
        for (dpi, quality) in steps {
            try flatten(document, dpi: dpi, quality: quality, to: output)
            if OutputFile.size(of: output) <= bytes { return }
        }
        throw ConversionError.tooBigForTarget
    }

    // MARK: - Words

    /// Stored text, or text read from the pictures if the PDF is a scan.
    static func text(_ document: PDFDocument, name: String) throws -> String {
        var pages: [String] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            var words = page.string ?? ""
            if words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                words = try autoreleasepool {
                    try OCR.lines(in: render(page, dpi: 200)).map(\.text).joined(separator: "\n")
                }
            }
            pages.append(words)
        }
        let result = pages.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw ConversionError.noText(name) }
        return result + "\n"
    }

    /// Adds invisible text to scanned pages. Pages that already have text are copied unchanged.
    /// - Returns: false if every page already had text.
    static func makeSearchable(_ document: PDFDocument, to output: URL) throws -> Bool {
        let writer = try PDFWriter(output)
        var changed = false
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let size = displaySize(page)
            let hasText = !(page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasText {
                writer.addPage(size) { context, _ in page.draw(with: .cropBox, to: context) }
            } else {
                changed = true
                try autoreleasepool {
                    let image = try render(page, dpi: 200)
                    try writer.addPage(size, image: image, in: CGRect(origin: .zero, size: size),
                                       quality: 0.8, text: OCR.lines(in: image))
                }
            }
        }
        try writer.finish()
        return changed
    }
}
