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
            let order: [OutputFormat] = [.jpeg, .png, .heic, .webp, .tiff, .gif, .pdf]
            return order.filter { format in
                OutputFormat.available.contains(format)
                    && !batch.urls.allSatisfy { isAlready($0, format) }
            }.map { format in
                make(format.displayName, .image(ConversionSettings(
                    format: format, quality: format == .pdf || format == .heic ? 0.9 : 0.92)))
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
            return choices
        case .audio:
            return named([("m4a", "M4A"), ("mp3", "MP3"), ("audio-wav", "WAV")])
        case .text, .document:
            return named([("doc-pdf", "PDF"), ("doc-docx", "DOCX"), ("doc-txt", "TXT"),
                          ("doc-rtf", "RTF"), ("doc-html", "HTML"), ("doc-epub", "EPUB"),
                          ("doc-md", "MD")])
        case .webPage:
            return named([("web-pdf", "PDF"), ("web-text", "TXT")])
        }
    }
}

extension Goal {
    func titled(_ title: String) -> Goal {
        Goal(id: id, action: action, title: title, detail: detail, symbol: symbol,
             operation: operation, nameSuffix: nameSuffix, interaction: interaction, isMain: isMain)
    }
}
