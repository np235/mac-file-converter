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
        case .spreadsheet: preferred = ["XLSX", "CSV"]
        case .webPage: preferred = ["PDF"]
        }
        let choices = formatChoices(for: batch)
        return preferred.lazy.compactMap { title in choices.first { $0.title == title } }.first
    }

    /// Plain "turn it into this file type" choices, titled by the type. Used by the wheel.
    /// A type every file already has is left out.
    public static func formatChoices(for batch: Batch) -> [Goal] {
        let all = goals(for: batch)
        let ffmpeg = ExternalTool.ffmpeg.isInstalled
        let pandoc = ExternalTool.pandoc.isInstalled
        /// Existing buttons, renamed to their file type. Missing ones can't be done here.
        func named(_ pairs: [(String, String)]) -> [Goal] {
            pairs.compactMap { id, title in all.first { $0.id == id }?.titled(title) }
        }
        func make(_ title: String, _ operation: Operation, _ detail: String? = nil) -> Goal {
            Goal(id: "to-\(title.lowercased())", action: .convert, title: title, detail: detail ?? "",
                 operation: operation)
        }
        func allAre(_ ext: String) -> Bool {
            batch.urls.allSatisfy { $0.pathExtension.lowercased() == ext }
        }
        /// Documents: Pandoc is needed to write some types, and to read others.
        func documents(_ formats: [DocumentFormat], readOnlyByPandoc: Bool = false) -> [Goal] {
            formats.filter { format in
                !allAre(format.rawValue) && !(format == .md && allAre("markdown"))
                    && (pandoc || (!format.needsPandoc && !readOnlyByPandoc))
            }.map { make($0.displayName, .document($0)) }
        }
        let pictures: [OutputFormat] = [.png, .jpeg]

        switch batch.kind {
        case .image:
            // The first eight are on the wheel unless changed in Settings.
            let order: [OutputFormat] = [.jpeg, .png, .heic, .webp, .tiff, .gif, .pdf, .avif, .bmp, .ico,
                                         .jp2, .icns, .tga]
            let images = order.filter { format in
                OutputFormat.available.contains(format)
                    && !batch.urls.allSatisfy { isAlready($0, format) }
            }.map { format in
                let quality: Double = format == .avif ? 0.85 : format == .pdf || format == .heic ? 0.9 : 0.92
                return make(format.displayName == "JP2" ? "JP2" : format.displayName,
                            .image(ConversionSettings(format: format, quality: quality)))
            }
            // The words in the picture, read on this Mac.
            let words = [DocumentFormat.txt, .docx, .md].map {
                make($0.displayName, .readWords($0), "The words in the picture")
            }
            return images + words

        case .pdf:
            let layout = "Words and pictures, simpler layout"
            var choices = [make("JPEG", .pdfToImages(.jpeg)), make("PNG", .pdfToImages(.png)),
                           make("DOCX", .document(.docx), layout), make("TXT", .pdfToText)]
            if pandoc { choices.append(make("PPTX", .document(.pptx), "Each page as a slide")) }
            choices.append(make("XLSX", .document(.xlsx), "Lines of text as rows"))
            if pandoc { choices += [make("EPUB", .document(.epub), layout), make("MD", .document(.md), layout)] }
            choices += [make("HEIC", .pdfToImages(.heic)), make("TIFF", .pdfToImages(.tiff))]
            if OutputFormat.available.contains(.webp) { choices.append(make("WebP", .pdfToImages(.webp))) }
            choices += [make("HTML", .document(.html), layout), make("RTF", .document(.rtf), layout),
                        make("ODT", .document(.odt), layout), make("CSV", .document(.csv), "Lines of text as rows")]
            return choices

        case .video:
            var choices: [Goal] = []
            if !allAre("mp4") { choices += named([("mp4", "MP4")]) }
            if !allAre("mov") { choices += named([("mov", "MOV")]) }
            choices += named([("gif", "GIF"), ("sound-mp3", "MP3"), ("sound", "M4A")])
            choices.append(make("WAV", .audio(.wav, small: false)))
            if ffmpeg {
                if !allAre("mkv") { choices.append(make("MKV", .video(VideoSettings(container: .mkv)))) }
                if !allAre("webm") { choices.append(make("WebM", .video(VideoSettings(container: .webm)))) }
                if !allAre("avi") { choices.append(make("AVI", .video(VideoSettings(container: .avi)))) }
                for format in [AudioFormat.flac, .aac, .ogg, .opus] {
                    choices.append(make(format.displayName, .audio(format, small: false), "Just the sound"))
                }
            }
            choices.append(make("AIFF", .audio(.aiff, small: false), "Just the sound"))
            if ExternalTool.gif2webp.isInstalled {
                choices.append(make("WebP", .videoToWebP, "A moving picture, smaller than a GIF"))
            }
            choices += pictures.map { make($0.displayName, .videoFrame($0), "A still from the middle") }
            return choices

        case .audio:
            var choices = named([("mp3", "MP3"), ("m4a", "M4A"), ("audio-wav", "WAV")])
            let more: [AudioFormat] = [.flac, .aac, .aiff, .ogg, .opus, .alac, .caf, .wma]
            for format in more
            where !batch.urls.allSatisfy({ format.matches($0.pathExtension.lowercased()) })
                && (!format.needsFFmpeg || ffmpeg) {
                choices.append(make(format.displayName, .audio(format, small: false),
                                    format == .alac ? "Apple Lossless, full quality" : nil))
            }
            return choices

        case .text, .document:
            let pptx = batch.urls.contains { $0.pathExtension.lowercased() == "pptx" }
            var choices = documents([.pdf, .docx, .txt, .rtf, .html, .epub, .md, .odt, .pptx],
                                    readOnlyByPandoc: pptx)
            // Pages as pictures need a PDF first, which PowerPoint files only get through Pandoc.
            if pandoc || !pptx {
                choices += pictures.map { make($0.displayName, .pagesAsImages($0), "One picture per page") }
            }
            return choices

        case .spreadsheet:
            var choices = documents([.xlsx, .csv, .pdf, .html, .json, .tsv, .md, .docx, .txt, .odt, .rtf,
                                     .epub, .pptx]).filter { goal in
                // These are made from a web page table by Pandoc.
                pandoc || !["DOCX", "ODT", "RTF", "EPUB", "PPTX"].contains(goal.title)
            }
            choices += pictures.map { make($0.displayName, .pagesAsImages($0), "One picture per page") }
            return choices

        case .webPage:
            var choices = named([("web-pdf", "PDF")])
            choices += pictures.map { make($0.displayName, .pagesAsImages($0), "One picture per page") }
            choices += named([("web-text", "TXT")])
            if pandoc {
                for format in [DocumentFormat.docx, .md, .epub, .odt, .rtf] {
                    choices.append(make(format.displayName, .document(format)))
                }
            }
            // A web address can be saved as a page. A saved page already is one.
            if !batch.urls.allSatisfy(\.isFileURL) { choices.append(make("HTML", .document(.html), "The page itself")) }
            return choices
        }
    }

    /// The wheel's share of `formatChoices`: eight types ("Open app" is in the middle).
    /// - Parameter picks: the types chosen in Settings for this kind of file, if any. They
    ///   keep the usual order. A pick these files can't become (their own type) is left out.
    public static func wheelChoices(for batch: Batch, picks: [String]? = nil) -> [Goal] {
        let all = formatChoices(for: batch)
        guard let picks, !picks.isEmpty else { return Array(all.prefix(wheelLimit)) }
        return Array(all.filter { picks.contains($0.title) }.prefix(wheelLimit))
    }

    /// Every type this kind of file can become on this Mac, in the usual order, for
    /// choosing what goes on the wheel.
    public static func allTypes(for kind: FileKind) -> [String] {
        var titles: [String] = []
        for ext in extensions[kind] ?? [] {
            let batch = Batch(kind: kind, urls: [URL(fileURLWithPath: "/tmp/sample.\(ext)")])
            for goal in formatChoices(for: batch) where !titles.contains(goal.title) {
                // Keeps the order of the first file type that offers it.
                titles.append(goal.title)
            }
        }
        // The usual order. Two different files, so neither one's own type is left out.
        let pair: [FileKind: [String]] = [.image: ["png", "jpg"], .pdf: ["pdf"], .video: ["mp4", "mov"],
                                          .audio: ["mp3", "wav"], .text: ["txt", "md"], .document: ["docx", "odt"],
                                          .spreadsheet: ["xlsx", "csv"], .webPage: ["html"]]
        let samples = (pair[kind] ?? []).map { URL(fileURLWithPath: "/tmp/sample.\($0)") }
        let order = formatChoices(for: Batch(kind: kind, urls: samples)).map(\.title)
        return titles.sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
    }

    /// The types on the wheel when nothing is chosen in Settings.
    public static func standardWheelTypes(for kind: FileKind) -> [String] {
        Array(allTypes(for: kind).prefix(wheelLimit))
    }

    public static let wheelLimit = 8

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
