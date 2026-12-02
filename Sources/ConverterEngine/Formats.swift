import Foundation

extension Engine {

    /// The type these files are most likely to be turned into, for the wheel to point out.
    public static func suggestedFormat(for batch: Batch) -> Goal? {
        // Best first. A file's own type isn't a choice, so the next one is used.
        let preferred: [String]
        switch batch.kind {
        case .image: preferred = ["JPEG", "PDF"]       // opens anywhere; a JPEG is sent as a PDF
        case .pdf: preferred = ["JPEG"]                // a picture of the page
        case .video: preferred = ["MP4", "MP3", "M4A"] // plays anywhere; from an MP4, the sound
        case .audio: preferred = ["MP3", "M4A", "WAV"]
        case .text, .document: preferred = ["PDF", "DOCX", "TXT"]
        case .webPage: preferred = ["PDF"]
        }
        let choices = formatChoices(for: batch)
        return preferred.lazy.compactMap { title in choices.first { $0.title == title } }.first
    }

    /// Plain "turn it into this file type" choices, titled by the type. Used by the wheel.
    /// A type every file already has is left out.
    public static func formatChoices(for batch: Batch) -> [Goal] {
        let all = goals(for: batch)
        /// Existing buttons, renamed to their file type. Missing ones can't be done here.
        func named(_ pairs: [(String, String)]) -> [Goal] {
            pairs.compactMap { id, title in all.first { $0.id == id }?.titled(title) }
        }
        func make(_ title: String, _ operation: Operation) -> Goal {
            Goal(id: "to-\(title.lowercased())", action: .convert, title: title, operation: operation)
        }
        func allAre(_ ext: String) -> Bool {
            batch.urls.allSatisfy { $0.pathExtension.lowercased() == ext }
        }

        switch batch.kind {
        case .image:
            // The first seven fit on the wheel.
            let order: [OutputFormat] = [.jpeg, .png, .heic, .webp, .tiff, .gif, .pdf, .avif, .bmp, .ico]
            return order.filter { format in
                OutputFormat.available.contains(format)
                    && !batch.urls.allSatisfy { isAlready($0, format) }
            }.map { format in
                let quality: Double = format == .avif ? 0.85 : format == .pdf || format == .heic ? 0.9 : 0.92
                return make(format.displayName, .image(ConversionSettings(format: format, quality: quality)))
            }
        case .pdf:
            let pictures: [OutputFormat] = [.jpeg, .png, .heic, .tiff]
            return pictures.map { make($0.displayName, .pdfToImages($0)) }
                + [make("TXT", .pdfToText)]
        case .video:
            var choices: [Goal] = []
            if !allAre("mp4") { choices += named([("mp4", "MP4")]) }
            if !allAre("mov") { choices += named([("mov", "MOV")]) }
            choices += named([("gif", "GIF"), ("sound", "M4A"), ("sound-mp3", "MP3")])
            choices.append(make("WAV", .audio(.wav, small: false)))
            if ExternalTool.ffmpeg.isInstalled {
                if !allAre("mkv") { choices.append(make("MKV", .video(VideoSettings(container: .mkv)))) }
                if !allAre("webm") { choices.append(make("WebM", .video(VideoSettings(container: .webm)))) }
                choices.append(make("FLAC", .audio(.flac, small: false)))
            }
            return choices
        case .audio:
            var choices = named([("m4a", "M4A"), ("mp3", "MP3"), ("audio-wav", "WAV")])
            for format in [AudioFormat.flac, .aiff, .opus]
            where !batch.urls.allSatisfy({ format.matches($0.pathExtension.lowercased()) })
                && (!format.needsFFmpeg || ExternalTool.ffmpeg.isInstalled) {
                choices.append(make(format.displayName, .audio(format, small: false)))
            }
            return choices
        case .text, .document:
            return named([("doc-pdf", "PDF"), ("doc-docx", "DOCX"), ("doc-txt", "TXT"),
                          ("doc-rtf", "RTF"), ("doc-html", "HTML"), ("doc-epub", "EPUB"),
                          ("doc-md", "MD"), ("doc-odt", "ODT")])
        case .webPage:
            var choices = named([("web-pdf", "PDF"), ("web-text", "TXT")])
            // Saved pages, not web addresses, can become documents.
            if ExternalTool.pandoc.isInstalled, batch.urls.allSatisfy(\.isFileURL) {
                for format in [DocumentFormat.docx, .md, .epub, .odt, .rtf] {
                    choices.append(make(format.rawValue.uppercased(), .document(format)))
                }
            }
            return choices
        }
    }

    /// The wheel's share of `formatChoices`: it has room for seven types and "Open app".
    public static func wheelChoices(for batch: Batch) -> [Goal] {
        Array(formatChoices(for: batch).prefix(wheelLimit))
    }

    public static let wheelLimit = 7

    /// One way to change one file type into another, such as HEIC to JPEG.
    public struct Route: Hashable, Sendable {
        public let from: String
        public let to: String

        public init(from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    /// Every type-to-type change this Mac can make now, each counted once. Same-type
    /// choices, tools (shrink, rotate…) and other names for the same type don't count.
    public static func conversionRoutes() -> [Route] {
        // Other endings for the same type, counted once.
        let aliases: Set<String> = ["jpeg", "heif", "tif", "mpeg", "m2ts", "aif", "markdown", "htm"]
        var routes: [Route] = []
        for kind in FileKind.allCases {
            for ext in extensions[kind] ?? [] where !aliases.contains(ext) {
                let batch = Batch(kind: kind, urls: [URL(fileURLWithPath: "/tmp/sample.\(ext)")])
                routes += formatChoices(for: batch).map { Route(from: ext.uppercased(), to: $0.title.uppercased()) }
            }
        }
        // A web address typed in.
        let web = Batch(kind: .webPage, urls: [URL(string: "https://example.com")!])
        routes += formatChoices(for: web).map { Route(from: "WEB ADDRESS", to: $0.title.uppercased()) }
        return routes
    }

    /// How many types can be opened, each counted once.
    public static var inputTypeCount: Int { Set(conversionRoutes().map(\.from)).count }
}

extension Goal {
    func titled(_ title: String) -> Goal {
        Goal(id: id, action: action, title: title, detail: detail, symbol: symbol,
             operation: operation, nameSuffix: nameSuffix, interaction: interaction, isMain: isMain)
    }
}
