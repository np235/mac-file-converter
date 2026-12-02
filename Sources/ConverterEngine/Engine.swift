import AVFoundation
import Foundation
import PDFKit
import UniformTypeIdentifiers

/// The one entry point for every front end: main window, wheel, menu bar,
/// Finder and watched folders.
public enum Engine {

    static let extensions: [FileKind: [String]] = [
        .image: ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "webp", "bmp"]
            + ImageConverter.extraInputs,
        .pdf: ["pdf"],
        .video: ["mov", "mp4", "m4v", "mkv", "avi", "webm", "wmv", "flv", "mpg", "mpeg", "3gp", "mts", "m2ts"],
        .audio: ["m4a", "wav", "mp3", "aac", "aif", "aiff", "flac", "caf", "ogg", "opus", "wma"],
        .text: ["txt", "rtf", "md", "markdown"],
        .document: ["docx", "doc", "odt", "epub", "pptx"],
        .spreadsheet: Tables.inputs,
        .webPage: ["html", "htm"],
    ]

    /// Everything that can be opened.
    public static let openableTypes: [UTType] = extensions.values.flatMap { $0 }
        .compactMap { UTType(filenameExtension: $0) }

    // MARK: - Detecting what was dropped

    public static func kind(of url: URL) throws -> FileKind {
        if !url.isFileURL {
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                throw ConversionError.badAddress
            }
            return .webPage
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ConversionError.missing(url.lastPathComponent)
        }
        let ext = url.pathExtension.lowercased()
        if let match = extensions.first(where: { $0.value.contains(ext) }) { return match.key }
        throw ConversionError.unsupported(url.lastPathComponent)
    }

    /// Groups what was dropped by kind. Folders are opened up, including folders inside them.
    public static func batches(for urls: [URL]) throws -> [Batch] {
        guard !urls.isEmpty else { throw ConversionError.nothingDropped }
        var order: [FileKind] = []
        var groups: [FileKind: [URL]] = [:]
        func add(_ url: URL, _ kind: FileKind) {
            if groups[kind] == nil { order.append(kind) }
            if !(groups[kind]?.contains(url) ?? false) { groups[kind, default: []].append(url) }
        }
        for url in urls {
            if url.isFileURL, isFolder(url) {
                for file in files(in: url) {
                    if let kind = try? kind(of: file) { add(file, kind) }
                }
            } else {
                add(url, try kind(of: url))
            }
        }
        guard !order.isEmpty else { throw ConversionError.emptyFolder }
        return order.map { Batch(kind: $0, urls: groups[$0]!) }
    }

    /// For callers that need exactly one kind.
    public static func batch(for urls: [URL]) throws -> Batch {
        let found = try batches(for: urls)
        guard found.count == 1 else { throw ConversionError.mixedKinds }
        return found[0]
    }

    private static func isFolder(_ url: URL) -> Bool {
        // Documents such as .rtfd are folders underneath, and are left alone.
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    private static func files(in folder: URL) -> [URL] {
        let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var found: [URL] = []
        while let url = walker?.nextObject() as? URL, found.count < 2000 {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                found.append(url)
            }
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Turns typed text such as "example.com" into a web address.
    public static func webAddress(from text: String) throws -> URL {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.isEmpty || address.contains(where: \.isWhitespace) {
            throw ConversionError.badAddress
        }
        if !address.contains("://") { address = "https://" + address }
        guard let url = URL(string: address),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, host.contains(".") || host == "localhost" else {
            throw ConversionError.badAddress
        }
        return url
    }

    // MARK: - Doing the work

    /// Processes the files. One file failing does not stop the others.
    /// Cancelling the task stops early and returns only the files already handled.
    @MainActor
    public static func run(_ goal: Goal, on batch: Batch, options: RunOptions = RunOptions(),
                           progress: ((Int) -> Void)? = nil) async -> [FileResult] {
        // Combining uses every file at once; everything else goes one at a time.
        let jobs = goal.operation.combinesAll ? [batch.urls] : batch.urls.map { [$0] }
        var results: [FileResult] = []
        for (index, inputs) in jobs.enumerated() {
            if Task.isCancelled { break }
            progress?(index)
            let outcome: Outcome
            do {
                outcome = try await process(inputs, kind: batch.kind, goal: goal, options: options)
            } catch is CancellationError {
                break
            } catch let error as ConversionError {
                switch error {
                case .passwordNeeded, .wrongPassword:
                    outcome = .needsPassword(error.localizedDescription)
                default:
                    outcome = .failed(error.localizedDescription)
                }
            } catch {
                outcome = .failed(error.localizedDescription)
            }
            results.append(FileResult(input: inputs[0], outcome: outcome))
        }
        return results
    }

    private struct Product {
        var item: URL
        var name: String?
        var note: String?
    }

    private struct Nothing: Error { let reason: String }

    /// Runs off the main thread.
    private static func process(_ inputs: [URL], kind: FileKind, goal: Goal,
                                options: RunOptions) async throws -> Outcome {
        for input in inputs where input.isFileURL
            && !FileManager.default.fileExists(atPath: input.path) {
            throw ConversionError.missing(input.lastPathComponent)
        }
        let work = try OutputFile.workFolder()
        defer { OutputFile.discard(work) }

        let first = inputs[0]
        var product: Product
        do {
            product = try await produce(inputs, kind: kind, goal: goal, options: options, work: work)
        } catch let nothing as Nothing {
            return .skipped(nothing.reason)
        }
        try Task.checkCancellation()

        // A shrink that saves less than 10% isn't worth a second file.
        if goal.action == .shrink, goal.interaction != .targetSize, first.isFileURL,
           Double(OutputFile.size(of: product.item)) > Double(OutputFile.size(of: first)) * 0.9 {
            return .skipped("It's already small, so I left it as it is.")
        }

        let folder: URL
        if let chosen = options.outputFolder {
            try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
            folder = chosen
        } else if first.isFileURL {
            folder = first.deletingLastPathComponent()
        } else {
            folder = options.webOutputFolder
                ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        var name = product.name ?? first.deletingPathExtension().lastPathComponent
        if let suffix = goal.nameSuffix { name += " (\(suffix))" }
        return .saved([try OutputFile.move(product.item, into: folder, name: name)], note: product.note)
    }

    private static func produce(_ inputs: [URL], kind: FileKind, goal: Goal, options: RunOptions,
                                work: URL) async throws -> Product {
        let input = inputs[0]
        let fileName = input.lastPathComponent
        let baseName = OutputFile.shortened(input.deletingPathExtension().lastPathComponent)
        let ext = input.pathExtension.lowercased()
        func out(_ ext: String) -> URL { work.appendingPathComponent("output.\(ext)") }
        func pdf() throws -> PDFDocument { try PDFTools.open(input, password: options.password) }

        switch goal.operation {

        case .image(let settings):
            if goal.action == .convert, goal.nameSuffix == nil, settings.maxPixelSize == nil,
               !settings.removeDetails, isAlready(input, settings.format) {
                throw Nothing(reason: "Already a \(settings.format.displayName), so there was nothing to change.")
            }
            let output = out(settings.format.fileExtension)
            try await ImageConverter.convert(input, to: output, settings: settings)
            return Product(item: output)

        case .imageTargetSize:
            guard let target = options.targetBytes else { throw ConversionError.tooBigForTarget }
            if OutputFile.size(of: input) <= target { throw Nothing(reason: "It's already under that size.") }
            let output = out("jpg")
            try ImageConverter.fit(input, under: target, to: output)
            return Product(item: output)

        case .imagesToOnePDF:
            let output = out("pdf")
            try ImageConverter.writePDF(inputs, to: output,
                                        settings: ConversionSettings(format: .pdf, quality: 0.85))
            return Product(item: output)

        case .rotate(let degrees):
            if kind == .video {
                let isMOV = ext == "mov"
                let output = out(isMOV ? "mov" : "mp4")
                try await MediaTools.rotate(input, degrees: degrees, to: output,
                                            type: isMOV ? .mov : .mp4, work: work)
                return Product(item: output)
            }
            if kind == .pdf {
                let document = try pdf()
                for index in 0..<document.pageCount {
                    if let page = document.page(at: index) { page.rotation = (page.rotation + degrees) % 360 }
                }
                let output = out("pdf")
                try PDFTools.save(document, to: output)
                return Product(item: output)
            }
            let format = ImageConverter.keepFormat(for: input)
            let output = out(format.fileExtension)
            try ImageConverter.write(ImageConverter.rotated(ImageConverter.load(input), degrees: degrees),
                                     to: output, format: format)
            return Product(item: output)

        case .cropShape(let width, let height):
            if kind == .video {
                let output = out("mp4")
                guard try await MediaTools.crop(input, shape: CGSize(width: width, height: height),
                                                to: output, work: work) else {
                    throw Nothing(reason: "It's already that shape.")
                }
                return Product(item: output)
            }
            let image = try ImageConverter.load(input)
            let area = ImageConverter.centredArea(imageWidth: image.width, imageHeight: image.height,
                                                  shape: CGSize(width: width, height: height))
            if area.width > 0.999, area.height > 0.999 { throw Nothing(reason: "It's already that shape.") }
            let format = ImageConverter.keepFormat(for: input)
            let output = out(format.fileExtension)
            try ImageConverter.write(ImageConverter.cropped(image, to: area), to: output, format: format)
            return Product(item: output)

        case .scan:
            let output = out("pdf")
            let uncropped = try Scanner.pdf(from: inputs, to: output)
            var note: String?
            if uncropped > 0 {
                let which = inputs.count > 1 ? " in \(uncropped) of the photos" : ""
                note = "I couldn't find the paper's edges\(which), so the whole photo was kept."
            }
            return Product(item: output, note: note)

        case .readWords(let format):
            let lines = try OCR.lines(in: ImageConverter.load(input, maxPixelSize: 3000)).map(\.text)
            guard !lines.isEmpty else { throw ConversionError.noText(fileName) }
            let output = out(format.rawValue)
            try TextTools.writeWords(lines, as: format, to: output)
            return Product(item: output)

        case .copyText:
            let lines = try OCR.lines(in: ImageConverter.load(input, maxPixelSize: 3000))
            guard !lines.isEmpty else { throw ConversionError.noText(fileName) }
            let output = out("txt")
            try (lines.map(\.text).joined(separator: "\n") + "\n")
                .write(to: output, atomically: true, encoding: .utf8)
            return Product(item: output)

        case .safeToShare:
            switch kind {
            case .pdf:
                let output = out("pdf")
                try PDFTools.rewrite(pdf(), to: output)
                return Product(item: output)
            case .video, .audio:
                let output = out(ext)
                try await MediaTools.removeDetails(input, to: output)
                return Product(item: output)
            default:
                let format = ext == "gif" ? .gif : ImageConverter.keepFormat(for: input)
                let output = out(format.fileExtension)
                try await ImageConverter.convert(input, to: output, settings: ConversionSettings(
                    format: format, quality: 0.95, removeDetails: true))
                return Product(item: output)
            }

        case .webPDF:
            let output = out("pdf")
            let title = try await WebPDFRenderer().render(input, to: output)
            return Product(item: output, name: webName(input, title: title))

        case .webText:
            let page = out("pdf")
            let title = try await WebPDFRenderer().render(input, to: page)
            let output = out("txt")
            try PDFTools.text(PDFTools.open(page, password: nil), name: fileName)
                .write(to: output, atomically: true, encoding: .utf8)
            return Product(item: output, name: webName(input, title: title))

        case .pdfMerge:
            let output = out("pdf")
            try PDFTools.merge(inputs, password: options.password, to: output)
            return Product(item: output)

        case .pdfSplit:
            let document = try pdf()
            guard document.pageCount > 1 else { throw Nothing(reason: "It only has one page.") }
            let folder = work.appendingPathComponent("pages", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<document.pageCount {
                try Task.checkCancellation()
                try PDFTools.write([index], of: document,
                                   to: folder.appendingPathComponent("\(baseName) page \(index + 1).pdf"))
            }
            return Product(item: folder)

        case .pdfExtractPages:
            let document = try pdf()
            let pages = try PDFTools.parseRange(options.pageRange, pageCount: document.pageCount)
            let output = out("pdf")
            try PDFTools.write(pages, of: document, to: output)
            return Product(item: output)

        case .pdfShrink(let strong):
            let output = out("pdf")
            guard try PDFTools.shrink(input, document: pdf(), strong: strong, to: output) else {
                throw Nothing(reason: "It's already small, so I left it as it is.")
            }
            return Product(item: output)

        case .pdfTargetSize:
            guard let target = options.targetBytes else { throw ConversionError.tooBigForTarget }
            if OutputFile.size(of: input) <= target { throw Nothing(reason: "It's already under that size.") }
            let output = out("pdf")
            try PDFTools.fit(pdf(), under: target, to: output)
            return Product(item: output)

        case .pdfToImages(let format):
            return try pictures(of: pdf(), as: format, baseName: baseName, work: work)

        case .pagesAsImages(let format):
            let laidOut = work.appendingPathComponent("laid out.pdf")
            var name: String?
            if kind == .webPage {
                name = webName(input, title: try await WebPDFRenderer().render(input, to: laidOut))
            } else {
                try await TextTools.convert(input, to: .pdf, output: laidOut)
            }
            var product = try pictures(of: PDFTools.open(laidOut, password: nil), as: format,
                                       baseName: name.map { OutputFile.shortened($0) } ?? baseName, work: work)
            product.name = name
            return product

        case .pdfToText:
            let output = out("txt")
            try PDFTools.text(pdf(), name: fileName).write(to: output, atomically: true, encoding: .utf8)
            return Product(item: output)

        case .pdfSearchable:
            let output = out("pdf")
            guard try PDFTools.makeSearchable(pdf(), to: output) else {
                throw Nothing(reason: "You can already select the words in this one.")
            }
            return Product(item: output)

        case .pdfUnlock:
            guard PDFDocument(url: input)?.isEncrypted == true else {
                throw Nothing(reason: "It doesn't have a password.")
            }
            let output = out("pdf")
            try PDFTools.rewrite(pdf(), to: output)
            return Product(item: output)

        case .document(let format):
            if ext == format.rawValue || (format == .md && ext == "markdown") {
                throw Nothing(reason: "It's already that type, so there was nothing to change.")
            }
            let output = out(format.rawValue)
            if !input.isFileURL {
                // A web address: the page as the browser shows it, saved first.
                let (html, title) = try await WebPDFRenderer().html(input)
                let page = work.appendingPathComponent("page.html")
                try html.write(to: page, atomically: true, encoding: .utf8)
                if format == .html {
                    try FileManager.default.moveItem(at: page, to: output)
                } else {
                    try await TextTools.convert(page, to: format, output: output)
                }
                return Product(item: output, name: webName(input, title: title))
            }
            try await TextTools.convert(input, to: format, output: output)
            return Product(item: output)

        case .documentsToOnePDF:
            let output = out("pdf")
            try await TextTools.onePDF(inputs, work: work, output: output)
            return Product(item: output)

        case .video(var settings):
            if goal.interaction == .targetSize { settings.targetBytes = options.targetBytes }
            if let target = settings.targetBytes, OutputFile.size(of: input) <= target,
               ext == settings.container.rawValue {
                throw Nothing(reason: "It's already under that size.")
            }
            if goal.action == .convert, ext == settings.container.rawValue, goal.nameSuffix == nil,
               settings.maxShortSide == nil, settings.targetBytes == nil, !settings.hevc {
                try await requirePlayable(input)
                throw Nothing(reason: "Already an \(ext.uppercased()), so there was nothing to change.")
            }
            let output = out(settings.container.rawValue)
            try await MediaTools.video(input, settings: settings, to: output, work: work)
            return Product(item: output)

        case .videoToWebP:
            let output = out("webp")
            let shortened = try await MediaTools.animatedWebP(input, to: output, work: work)
            return Product(item: output, note: shortened
                ? "Moving pictures get big, so I used the first \(Int(MediaTools.gifSeconds)) seconds." : nil)

        case .videoFrame(let format):
            let output = out(format.fileExtension)
            try ImageConverter.write(try await MediaTools.frame(input, work: work), to: output, format: format)
            return Product(item: output, name: baseName + " still")

        case .videoToGIF:
            let output = out("gif")
            let shortened = try await MediaTools.gif(input, to: output, work: work)
            return Product(item: output, note: shortened
                ? "GIFs get very big, so I used the first \(Int(MediaTools.gifSeconds)) seconds." : nil)

        case .audio(let format, let small):
            if !small, kind == .audio, format.matches(ext) {
                try await requirePlayable(input)
                throw Nothing(reason: "Already an \(ext.uppercased()), so there was nothing to change.")
            }
            let output = out(format.fileExtension)
            try await MediaTools.audio(input, format: format, small: small, to: output, work: work)
            return Product(item: output)

        case .audioTargetSize:
            guard let target = options.targetBytes else { throw ConversionError.tooBigForTarget }
            if OutputFile.size(of: input) <= target { throw Nothing(reason: "It's already under that size.") }
            let output = out("m4a")
            try await MediaTools.audio(input, under: target, to: output, work: work)
            return Product(item: output)

        case .joinMedia:
            let output = out(kind == .video ? "mp4" : "m4a")
            try await MediaTools.join(inputs, video: kind == .video, to: output, work: work)
            return Product(item: output)
        }
    }

    /// One picture per page. A single page doesn't need a folder.
    private static func pictures(of document: PDFDocument, as format: OutputFormat, baseName: String,
                                 work: URL) throws -> Product {
        let folder = work.appendingPathComponent("pages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let file = folder.appendingPathComponent("\(baseName) page \(index + 1).\(format.fileExtension)")
            try autoreleasepool {
                try ImageConverter.write(PDFTools.render(page, dpi: 200), to: file, format: format)
            }
            files.append(file)
        }
        guard !files.isEmpty else { throw ConversionError.cannotWrite }
        return Product(item: files.count == 1 ? files[0] : folder)
    }

    /// So a damaged file isn't reported as "nothing to change".
    private static func requirePlayable(_ url: URL) async throws {
        guard let tracks = try? await AVURLAsset(url: url).load(.tracks), !tracks.isEmpty else {
            throw ConversionError.unreadable(url.lastPathComponent)
        }
    }

    private static func webName(_ url: URL, title: String?) -> String? {
        url.isFileURL ? nil : OutputFile.safeName(title) ?? url.host ?? "Web page"
    }

    // MARK: - Predicting size

    /// A guess at the total size of the new files, or nil when there's no good guess.
    @MainActor
    public static func estimatedSize(_ goal: Goal, on batch: Batch) async -> Int? {
        guard goal.interaction == .none, let first = batch.urls.first, first.isFileURL else { return nil }
        let total = batch.urls.reduce(0) { $0 + OutputFile.size(of: $1) }
        guard total > 0 else { return nil }

        func seconds() async -> Double? {
            var sum = 0.0
            for url in batch.urls {
                guard let value = try? await AVURLAsset(url: url).load(.duration).seconds else { return nil }
                sum += value
            }
            return sum
        }

        switch goal.operation {
        case .video(let settings):
            // VP9 sizes vary too much to guess.
            if settings.container == .webm { return nil }
            if let target = settings.targetBytes {
                return min(total, Int(Double(target) * 0.93) * batch.urls.count)
            }
            if let side = settings.maxShortSide {
                guard let length = await seconds() else { return nil }
                return min(total, Int((side >= 1080 ? 5_600_000.0 : 2_500_000) * length / 8))
            }
            return settings.hevc ? total * 6 / 10 : total

        case .audio(let format, let small):
            guard let length = await seconds() else { return nil }
            let bits: Double
            switch format {
            case .wav, .aiff: bits = 1_411_000
            case .flac: bits = 800_000
            case _ where small: bits = 96_000
            case .mp3: bits = 190_000
            case .opus: bits = 128_000
            case .aac, .wma: bits = 192_000
            case .ogg: bits = 160_000
            case .alac, .caf: bits = 700_000
            default: bits = 200_000
            }
            return Int(bits * length / 8)

        case .image, .pdfShrink, .imagesToOnePDF, .rotate, .cropShape, .safeToShare, .scan:
            // Tries it on the first file, then scales up for the rest.
            if batch.kind == .video || batch.kind == .audio { return total }
            let sample = goal.operation.combinesAll ? Array(batch.urls.prefix(2)) : [first]
            let sampleSize = sample.reduce(0) { $0 + OutputFile.size(of: $1) }
            // Big files would take too long to try.
            guard sampleSize > 0, sampleSize < 40_000_000,
                  let work = try? OutputFile.workFolder() else { return nil }
            defer { OutputFile.discard(work) }
            let results = await run(goal, on: Batch(kind: batch.kind, urls: sample),
                                    options: RunOptions(outputFolder: work))
            let made = results.flatMap(\.savedFiles).reduce(0) { $0 + OutputFile.size(of: $1) }
            if made == 0 {
                if case .skipped = results.first?.outcome { return total }
                return nil
            }
            return Int(Double(made) / Double(sampleSize) * Double(total))

        default:
            return nil
        }
    }
}
