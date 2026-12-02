import AppKit
import CoreText
import PDFKit

/// Text files and documents.
enum TextTools {

    static func plainString(_ url: URL) throws -> String {
        var encoding = String.Encoding.utf8
        if let text = try? String(contentsOf: url, usedEncoding: &encoding) { return text }
        if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        if let text = try? String(contentsOf: url, encoding: .windowsCP1252) { return text }
        throw ConversionError.unreadable(url.lastPathComponent)
    }

    /// Reads text, RTF and Word documents with Apple's own readers.
    static func read(_ url: URL) throws -> NSAttributedString {
        let ext = url.pathExtension.lowercased()
        if ["txt", "md", "markdown"].contains(ext) {
            return NSAttributedString(string: try plainString(url), attributes: [
                .font: NSFont.systemFont(ofSize: 12),
            ])
        }
        let types: [String: NSAttributedString.DocumentType] = [
            "rtf": .rtf, "docx": .officeOpenXML, "doc": .docFormat, "odt": .openDocument,
        ]
        guard let type = types[ext],
              let text = try? NSAttributedString(url: url, options: [.documentType: type],
                                                 documentAttributes: nil) else {
            throw ConversionError.unreadable(url.lastPathComponent)
        }
        return text
    }

    /// Lays text out on A4 pages. Each input starts on a new page.
    static func writePDF(_ texts: [NSAttributedString], to output: URL) throws {
        let writer = try PDFWriter(output)
        let area = CGRect(origin: .zero, size: PaperSize.a4).insetBy(dx: 54, dy: 54)
        for text in texts {
            let setter = CTFramesetterCreateWithAttributedString(text)
            var start = 0
            repeat {
                try Task.checkCancellation()
                var shown = 0
                writer.addPage(PaperSize.a4) { context, _ in
                    let frame = CTFramesetterCreateFrame(
                        setter, CFRange(location: start, length: 0),
                        CGPath(rect: area, transform: nil), nil)
                    context.textMatrix = .identity
                    CTFrameDraw(frame, context)
                    shown = CTFrameGetVisibleStringRange(frame).length
                }
                // Stops if something can't fit on a page at all.
                if shown == 0 { break }
                start += shown
            } while start < text.length
        }
        try writer.finish()
    }

    static func convert(_ input: URL, to format: DocumentFormat, output: URL) async throws {
        let ext = input.pathExtension.lowercased()
        let name = input.deletingPathExtension().lastPathComponent
        let isMarkdown = ext == "md" || ext == "markdown"
        let pandoc = ExternalTool.pandoc

        /// Pandoc doesn't know ".txt", and needs telling.
        func runPandoc(from source: URL, _ extra: [String]) async throws {
            var arguments: [String] = []
            if source.pathExtension.lowercased() == "txt" { arguments += ["-f", "markdown"] }
            arguments += [source.path, "-o", output.path] + extra
            try await pandoc.run(arguments, inputName: input.lastPathComponent,
                                 in: input.deletingLastPathComponent())
        }

        /// Pandoc can't read old Word files, so those become .docx first.
        func pandocSource() throws -> URL {
            guard ext == "doc" else { return input }
            let docx = output.deletingLastPathComponent().appendingPathComponent("source.docx")
            try writeAttributed(read(input), type: .officeOpenXML, to: docx)
            return docx
        }

        if ext == "html" || ext == "htm" {
            // Saved web pages go through Pandoc. PDF and text use the web page route instead.
            let extra: [String]
            switch format {
            case .md: extra = ["-t", "gfm"]
            case .txt: extra = ["-t", "plain"]
            case .epub: extra = ["--metadata", "title=\(name)"]
            case .rtf, .html: extra = ["--standalone"]
            default: extra = []
            }
            try await pandoc.run(["-f", "html", input.path, "-o", output.path] + extra,
                                 inputName: input.lastPathComponent, in: input.deletingLastPathComponent())
            guard FileManager.default.fileExists(atPath: output.path) else { throw ConversionError.cannotWrite }
            return
        }

        switch format {
        case .pdf:
            if isMarkdown || ((ext == "epub" || ext == "docx" || ext == "odt") && pandoc.isInstalled) {
                // Through a web page, which keeps headings, tables and pictures.
                let folder = output.deletingLastPathComponent()
                let page = folder.appendingPathComponent("page.html")
                if isMarkdown && !pandoc.isInstalled {
                    try Markdown.html(plainString(input), title: name)
                        .write(to: page, atomically: true, encoding: .utf8)
                } else {
                    let body = folder.appendingPathComponent("body.html")
                    try await pandoc.run(
                        [input.path, "-t", "html", "--embed-resources", "-o", body.path],
                        inputName: input.lastPathComponent, in: input.deletingLastPathComponent())
                    try Markdown.page(body: plainString(body), title: name)
                        .write(to: page, atomically: true, encoding: .utf8)
                }
                _ = try await WebPDFRenderer().render(page, to: output)
            } else if ext == "epub" {
                throw ConversionError.needsTool("Pandoc")
            } else {
                try writePDF([read(input)], to: output)
            }

        case .txt:
            if ext == "epub" {
                try await runPandoc(from: input, ["-t", "plain"])
            } else {
                try read(input).string.write(to: output, atomically: true, encoding: .utf8)
            }

        case .rtf:
            if ext == "epub" || isMarkdown && pandoc.isInstalled {
                try await runPandoc(from: input, ["--standalone"])
            } else {
                try writeAttributed(read(input), type: .rtf, to: output)
            }

        case .html:
            if isMarkdown {
                try Markdown.html(plainString(input), title: name)
                    .write(to: output, atomically: true, encoding: .utf8)
            } else if ext == "txt" {
                let body = "<pre style=\"font-family: inherit\">\(Markdown.escape(try plainString(input)))</pre>"
                try Markdown.page(body: body, title: name)
                    .write(to: output, atomically: true, encoding: .utf8)
            } else if pandoc.isInstalled {
                try await runPandoc(from: pandocSource(),
                                    ["--standalone", "--embed-resources", "--metadata", "pagetitle=\(name)"])
            } else {
                try writeAttributed(read(input), type: .html, to: output)
            }

        case .docx:
            if isMarkdown || ext == "epub" {
                try await runPandoc(from: input, [])
            } else {
                try writeAttributed(read(input), type: .officeOpenXML, to: output)
            }

        case .odt:
            if isMarkdown || ext == "epub" {
                try await runPandoc(from: input, [])
            } else {
                try writeAttributed(read(input), type: .openDocument, to: output)
            }

        case .epub:
            try await runPandoc(from: pandocSource(), ["--metadata", "title=\(name)"])

        case .md:
            if ext == "txt" {
                try plainString(input).write(to: output, atomically: true, encoding: .utf8)
            } else {
                try await runPandoc(from: pandocSource(), ["-t", "gfm"])
            }
        }
        guard FileManager.default.fileExists(atPath: output.path) else {
            throw ConversionError.cannotWrite
        }
    }

    private static func writeAttributed(_ text: NSAttributedString,
                                        type: NSAttributedString.DocumentType, to output: URL) throws {
        let data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: type])
        try data.write(to: output)
    }

    /// Several text files or documents, one after another in a single PDF.
    static func onePDF(_ inputs: [URL], work: URL, output: URL) async throws {
        var parts: [URL] = []
        for (index, input) in inputs.enumerated() {
            let folder = work.appendingPathComponent("part\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let part = folder.appendingPathComponent("part.pdf")
            try await convert(input, to: .pdf, output: part)
            parts.append(part)
        }
        try PDFTools.merge(parts, password: nil, to: output)
    }
}
