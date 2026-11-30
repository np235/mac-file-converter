import Foundation
import UniformTypeIdentifiers

/// The one entry point for every front end (main window now, wheel later).
public enum Engine {

    private static let imageTypes: [UTType] = [.jpeg, .png, .heic, .heif, .tiff, .gif, .webP, .bmp]

    /// Everything that can be opened.
    public static let openableTypes: [UTType] = imageTypes + [.html]

    // MARK: - Detecting what was dropped

    public static func kind(of url: URL) throws -> FileKind {
        if !url.isFileURL {
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                throw ConversionError.badAddress
            }
            return .webPage
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw ConversionError.missing(url.lastPathComponent)
        }
        if isDirectory.boolValue { throw ConversionError.folder }

        if let type = UTType(filenameExtension: url.pathExtension.lowercased()) {
            if imageTypes.contains(where: { type.conforms(to: $0) }) { return .image }
            if type.conforms(to: .html) { return .webPage }
        }
        throw ConversionError.unsupported(url.lastPathComponent)
    }

    public static func batch(for urls: [URL]) throws -> Batch {
        guard let first = urls.first else { throw ConversionError.nothingDropped }
        let firstKind = try kind(of: first)
        for url in urls.dropFirst() where try kind(of: url) != firstKind {
            throw ConversionError.mixedKinds
        }
        return Batch(kind: firstKind, urls: urls)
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

    // MARK: - Buttons

    public static func goals(for batch: Batch) -> [Goal] {
        switch batch.kind {
        case .webPage:
            return [
                Goal(id: "web-pdf", action: .convert, title: "Make it a PDF",
                     detail: "Neat A4 pages, ready to print or send", symbol: "doc.richtext",
                     settings: ConversionSettings(format: .pdf)),
            ]

        case .image:
            let all = [
                Goal(id: "jpeg", action: .convert, title: "Works everywhere",
                     detail: "JPEG photo any phone or computer can open", symbol: "photo",
                     settings: ConversionSettings(format: .jpeg, quality: 0.92)),
                Goal(id: "pdf", action: .convert, title: "Make it a PDF",
                     detail: "Each photo on its own A4 page", symbol: "doc.richtext",
                     settings: ConversionSettings(format: .pdf, quality: 0.9)),
                Goal(id: "png", action: .convert, title: "Keep it crisp",
                     detail: "PNG, best for screenshots and drawings", symbol: "sparkles",
                     settings: ConversionSettings(format: .png)),
                Goal(id: "email", action: .shrink, title: "Photo for email",
                     detail: "Much smaller, still looks good", symbol: "envelope",
                     settings: ConversionSettings(format: .jpeg, quality: 0.75, maxPixelSize: 2048),
                     nameSuffix: "email"),
                Goal(id: "small", action: .shrink, title: "Smallest file",
                     detail: "For websites and messages", symbol: "arrow.down.right.and.arrow.up.left",
                     settings: ConversionSettings(format: .jpeg, quality: 0.6, maxPixelSize: 1280),
                     nameSuffix: "small"),
            ]
            // Hide a conversion when every file is already in that format.
            return all.filter { goal in
                goal.action == .shrink
                    || !batch.urls.allSatisfy { isAlready($0, goal.settings.format) }
            }
        }
    }

    // MARK: - Doing the work

    /// Processes every file. One file failing does not stop the others.
    /// Cancelling the task stops early and returns only the files already handled.
    /// - Parameter webOutputFolder: where PDFs of web addresses go (they have no original).
    @MainActor
    public static func run(_ goal: Goal, on batch: Batch,
                           webOutputFolder: URL? = nil,
                           progress: ((Int) -> Void)? = nil) async -> [FileResult] {
        var results: [FileResult] = []
        for (index, url) in batch.urls.enumerated() {
            if Task.isCancelled { break }
            progress?(index)
            let outcome: Outcome
            do {
                switch batch.kind {
                case .image:
                    outcome = try await Task.detached(priority: .userInitiated) {
                        try processImage(url, goal: goal)
                    }.value
                case .webPage:
                    outcome = try await processWebPage(url, goal: goal, webOutputFolder: webOutputFolder)
                }
            } catch is CancellationError {
                break
            } catch {
                outcome = .failed(error.localizedDescription)
            }
            results.append(FileResult(input: url, outcome: outcome))
        }
        return results
    }

    private static func processImage(_ url: URL, goal: Goal) throws -> Outcome {
        let format = goal.settings.format
        let resizes = goal.settings.maxPixelSize != nil
        if goal.action == .convert, !resizes, isAlready(url, format) {
            return .skipped("Already a \(format.displayName), so there was nothing to change.")
        }

        let temporary = try OutputFile.temporary(extension: format.fileExtension)
        defer { OutputFile.discard(temporary) }
        try ImageConverter.convert(url, to: temporary, settings: goal.settings)

        // A shrink that saves less than 10% isn't worth a second file.
        if goal.action == .shrink,
           Double(OutputFile.size(of: temporary)) > Double(OutputFile.size(of: url)) * 0.9 {
            return .skipped("It's already small, so I left it as it is.")
        }
        let saved = try OutputFile.move(temporary,
                                        into: url.deletingLastPathComponent(),
                                        name: url.deletingPathExtension().lastPathComponent,
                                        suffix: goal.nameSuffix)
        return .saved(saved)
    }

    @MainActor
    private static func processWebPage(_ url: URL, goal: Goal,
                                       webOutputFolder: URL?) async throws -> Outcome {
        let temporary = try OutputFile.temporary(extension: "pdf")
        defer { OutputFile.discard(temporary) }
        let title = try await WebPDFRenderer().render(url, to: temporary)

        let folder: URL
        let name: String
        if url.isFileURL {
            folder = url.deletingLastPathComponent()
            name = url.deletingPathExtension().lastPathComponent
        } else {
            folder = webOutputFolder
                ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            name = OutputFile.safeName(title) ?? url.host ?? "Web page"
        }
        return .saved(try OutputFile.move(temporary, into: folder, name: name, suffix: goal.nameSuffix))
    }

    private static func isAlready(_ url: URL, _ format: OutputFormat) -> Bool {
        UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: format.type) ?? false
    }
}
