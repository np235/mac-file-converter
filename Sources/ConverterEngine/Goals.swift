import Foundation
import UniformTypeIdentifiers

extension Engine {

    /// Every button for these files. `isMain` ones are shown first.
    public static func goals(for batch: Batch) -> [Goal] {
        var goals: [Goal]
        let several = batch.urls.count > 1
        switch batch.kind {
        case .image: goals = imageGoals(batch, several: several)
        case .pdf: goals = pdfGoals(several: several)
        case .video: goals = videoGoals(several: several)
        case .audio: goals = audioGoals(batch, several: several)
        case .text, .document: goals = documentGoals(batch, several: several)
        case .webPage:
            goals = [
                Goal(id: "web-pdf", action: .convert, title: "Make it a PDF",
                     detail: "Neat A4 pages, ready to print or send", symbol: "doc.richtext",
                     operation: .webPDF),
                Goal(id: "web-text", action: .extract, title: "Get the words",
                     detail: "Just the text from the page", symbol: "text.alignleft",
                     operation: .webText),
            ]
        }
        return goals
    }

    public static func goal(id: String, for batch: Batch) -> Goal? {
        goals(for: batch).first { $0.id == id }
    }

    /// Named shortcuts to a goal, such as "Email". Only those that apply.
    public static func presets(for batch: Batch) -> [(name: String, goal: Goal)] {
        let table: [FileKind: [(String, String)]] = [
            .image: [("Email", "email"), ("Print", "print"), ("Social media", "social"), ("Archive", "archive")],
            .pdf: [("Email", "pdf-email"), ("Print", "pdf-print"), ("Archive", "pdf-safe")],
            .video: [("Email", "video-email"), ("Social media", "video-social"), ("Archive", "video-archive")],
            .audio: [("Email", "audio-small"), ("Archive", "audio-wav")],
        ]
        let all = goals(for: batch)
        return (table[batch.kind] ?? []).compactMap { name, id in
            all.first { $0.id == id }.map { (name, $0) }
        }
    }

    static func isAlready(_ url: URL, _ format: OutputFormat) -> Bool {
        UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: format.type) ?? false
    }

    private static func imageGoals(_ batch: Batch, several: Bool) -> [Goal] {
        func format(_ f: OutputFormat, _ quality: Double = 0.92, side: Int? = nil,
                    clean: Bool = false) -> Operation {
            .image(ConversionSettings(format: f, quality: quality, maxPixelSize: side, removeDetails: clean))
        }
        func allAre(_ f: OutputFormat) -> Bool { batch.urls.allSatisfy { isAlready($0, f) } }

        var goals: [Goal] = []
        if !allAre(.jpeg) {
            goals.append(Goal(id: "jpeg", action: .convert, title: "Works everywhere",
                              detail: "JPEG photo any phone or computer can open", symbol: "photo",
                              operation: format(.jpeg)))
        }
        goals.append(Goal(id: "pdf", action: .convert, title: "Make it a PDF",
                          detail: several ? "A separate PDF for each photo" : "Fitted on an A4 page",
                          symbol: "doc.richtext", operation: format(.pdf, 0.9),
                          isMain: !several))
        if several {
            goals.append(Goal(id: "one-pdf", action: .combine, title: "All in one PDF",
                              detail: "Each photo on its own page", symbol: "square.stack",
                              operation: .imagesToOnePDF, nameSuffix: "combined"))
        }
        goals += [
            Goal(id: "email", action: .shrink, title: "Photo for email",
                 detail: "Much smaller, still looks good", symbol: "envelope",
                 operation: format(.jpeg, 0.75, side: 2048), nameSuffix: "email"),
            Goal(id: "scan", action: .convert, title: "Searchable PDF",
                 detail: "For photos of letters and receipts", symbol: "doc.viewfinder",
                 operation: .scan(combined: false), nameSuffix: "scan"),
            Goal(id: "safe", action: .tidy, title: "Safe to share",
                 detail: "Removes location and camera details", symbol: "lock.shield",
                 operation: .safeToShare, nameSuffix: "safe"),
            Goal(id: "rename", action: .tidy, title: "Name it for me",
                 detail: "Reads the words and suggests a name", symbol: "character.cursor.ibeam",
                 operation: .copyText, interaction: .rename),
        ]
        if several {
            goals.append(Goal(id: "scan-one", action: .combine, title: "Scan into one PDF",
                              detail: "Straightened, searchable pages", symbol: "doc.viewfinder",
                              operation: .scan(combined: true), nameSuffix: "scan"))
        } else {
            goals += [
                Goal(id: "redact", action: .tidy, title: "Hide private parts",
                     detail: "Black out or blur before sharing", symbol: "eye.slash",
                     operation: .safeToShare, interaction: .redact),
                Goal(id: "crop", action: .tidy, title: "Crop", detail: "Keep only part of it",
                     symbol: "crop", operation: .safeToShare, interaction: .crop, isMain: false),
            ]
        }
        goals += [
            Goal(id: "copy-text", action: .extract, title: "Get the words",
                 detail: "Saves the text in the photo", symbol: "text.viewfinder",
                 operation: .copyText, nameSuffix: "words", isMain: false),
            Goal(id: "png", action: .convert, title: "Keep it crisp",
                 detail: "PNG, best for screenshots and drawings", symbol: "sparkles",
                 operation: format(.png), isMain: false),
            Goal(id: "small", action: .shrink, title: "Smallest file",
                 detail: "For websites and messages", symbol: "arrow.down.right.and.arrow.up.left",
                 operation: format(.jpeg, 0.6, side: 1280), nameSuffix: "small", isMain: false),
            Goal(id: "target", action: .shrink, title: "Fit under a size",
                 detail: "You choose the limit", symbol: "gauge.with.dots.needle.33percent",
                 operation: .imageTargetSize, nameSuffix: "smaller", interaction: .targetSize,
                 isMain: false),
            Goal(id: "social", action: .shrink, title: "For social media",
                 detail: "Good size, location removed", symbol: "person.2",
                 operation: format(.jpeg, 0.85, side: 2048, clean: true), nameSuffix: "social",
                 isMain: false),
            Goal(id: "print", action: .convert, title: "For printing",
                 detail: "Full size, top quality", symbol: "printer",
                 operation: format(.jpeg, 0.98), nameSuffix: "print", isMain: false),
            Goal(id: "archive", action: .convert, title: "For keeping",
                 detail: "HEIC, high quality in less space", symbol: "archivebox",
                 operation: format(.heic, 0.9), nameSuffix: "archive", isMain: false),
            Goal(id: "rotate-right", action: .tidy, title: "Turn right", symbol: "rotate.right",
                 operation: .rotate(degrees: 90), nameSuffix: "turned", isMain: false),
            Goal(id: "rotate-left", action: .tidy, title: "Turn left", symbol: "rotate.left",
                 operation: .rotate(degrees: 270), nameSuffix: "turned", isMain: false),
            Goal(id: "square", action: .tidy, title: "Make it square", detail: "Crops the middle",
                 symbol: "square", operation: .cropShape(width: 1, height: 1), nameSuffix: "square",
                 isMain: false),
            Goal(id: "wide", action: .tidy, title: "Make it widescreen", detail: "Crops to 16 by 9",
                 symbol: "rectangle", operation: .cropShape(width: 16, height: 9), nameSuffix: "wide",
                 isMain: false),
        ]
        return goals
    }

    private static func pdfGoals(several: Bool) -> [Goal] {
        var goals: [Goal] = []
        if several {
            goals.append(Goal(id: "merge", action: .combine, title: "Join into one PDF",
                              detail: "In the order shown", symbol: "square.stack",
                              operation: .pdfMerge, nameSuffix: "combined"))
        }
        goals += [
            Goal(id: "pdf-email", action: .shrink, title: "Email size", detail: "A smaller copy",
                 symbol: "envelope", operation: .pdfShrink(strong: false), nameSuffix: "email"),
            Goal(id: "searchable", action: .convert, title: "Searchable PDF",
                 detail: "Lets you select words in scans", symbol: "doc.text.magnifyingglass",
                 operation: .pdfSearchable, nameSuffix: "searchable"),
            Goal(id: "pdf-safe", action: .tidy, title: "Safe to share",
                 detail: "Removes author and hidden details", symbol: "lock.shield",
                 operation: .safeToShare, nameSuffix: "safe"),
        ]
        if !several {
            goals += [
                Goal(id: "redact", action: .tidy, title: "Hide private parts",
                     detail: "Black out or blur before sharing", symbol: "eye.slash",
                     operation: .safeToShare, interaction: .redact),
                Goal(id: "pages", action: .extract, title: "Pull out pages",
                     detail: "Keep just the pages you need", symbol: "doc.on.doc",
                     operation: .pdfExtractPages, nameSuffix: "pages", interaction: .pageRange),
            ]
        }
        goals += [
            Goal(id: "pdf-text", action: .extract, title: "Get the words",
                 detail: "Saves the text on its own", symbol: "text.alignleft",
                 operation: .pdfToText),
            Goal(id: "rename", action: .tidy, title: "Name it for me",
                 detail: "Suggests a name from the title", symbol: "character.cursor.ibeam",
                 operation: .pdfToText, interaction: .rename, isMain: several),
            Goal(id: "split", action: .extract, title: "Split into pages",
                 detail: "One PDF per page", symbol: "square.split.2x1", operation: .pdfSplit,
                 nameSuffix: "pages", isMain: false),
            Goal(id: "pdf-jpg", action: .extract, title: "Pages as photos", detail: "JPEG pictures",
                 symbol: "photo.on.rectangle", operation: .pdfToImages(.jpeg),
                 nameSuffix: "pictures", isMain: false),
            Goal(id: "pdf-png", action: .extract, title: "Pages as sharp pictures", detail: "PNG",
                 symbol: "photo.stack", operation: .pdfToImages(.png), nameSuffix: "pictures",
                 isMain: false),
            Goal(id: "pdf-small", action: .shrink, title: "Smallest file", detail: "Lower picture quality",
                 symbol: "arrow.down.right.and.arrow.up.left", operation: .pdfShrink(strong: true),
                 nameSuffix: "small", isMain: false),
            Goal(id: "target", action: .shrink, title: "Fit under a size", detail: "You choose the limit",
                 symbol: "gauge.with.dots.needle.33percent", operation: .pdfTargetSize,
                 nameSuffix: "smaller", interaction: .targetSize, isMain: false),
            Goal(id: "pdf-print", action: .convert, title: "For printing",
                 detail: "A flat copy that prints as it looks", symbol: "printer",
                 operation: .safeToShare, nameSuffix: "print", isMain: false),
            Goal(id: "rotate-right", action: .tidy, title: "Turn right", symbol: "rotate.right",
                 operation: .rotate(degrees: 90), nameSuffix: "turned", isMain: false),
            Goal(id: "rotate-left", action: .tidy, title: "Turn left", symbol: "rotate.left",
                 operation: .rotate(degrees: 270), nameSuffix: "turned", isMain: false),
            Goal(id: "unlock", action: .tidy, title: "Remove password",
                 detail: "Saves an unlocked copy", symbol: "lock.open", operation: .pdfUnlock,
                 nameSuffix: "unlocked", isMain: false),
        ]
        return goals
    }

    private static func videoGoals(several: Bool) -> [Goal] {
        var goals: [Goal] = []
        if several {
            goals.append(Goal(id: "join", action: .combine, title: "Join into one video",
                              detail: "In the order shown", symbol: "square.stack",
                              operation: .joinMedia, nameSuffix: "joined"))
        }
        goals += [
            Goal(id: "mp4", action: .convert, title: "Plays everywhere", detail: "MP4 video",
                 symbol: "play.rectangle", operation: .video(VideoSettings())),
            Goal(id: "video-email", action: .shrink, title: "Email size", detail: "Under 20 MB",
                 symbol: "envelope", operation: .video(VideoSettings(targetBytes: 20_000_000)),
                 nameSuffix: "email"),
            Goal(id: "video-smaller", action: .shrink, title: "Smaller video", detail: "720p, good quality",
                 symbol: "arrow.down.right.and.arrow.up.left",
                 operation: .video(VideoSettings(maxShortSide: 720)), nameSuffix: "smaller"),
            Goal(id: "sound", action: .extract, title: "Just the sound", detail: "Saves an audio file",
                 symbol: "waveform", operation: .audio(.m4a, small: false)),
            Goal(id: "gif", action: .convert, title: "Make a GIF", detail: "A short silent loop",
                 symbol: "sparkles.rectangle.stack", operation: .videoToGIF),
            Goal(id: "video-safe", action: .tidy, title: "Safe to share",
                 detail: "Removes location and device details", symbol: "lock.shield",
                 operation: .safeToShare, nameSuffix: "safe"),
            Goal(id: "target", action: .shrink, title: "Fit under a size", detail: "You choose the limit",
                 symbol: "gauge.with.dots.needle.33percent", operation: .video(VideoSettings()),
                 nameSuffix: "smaller", interaction: .targetSize, isMain: false),
            Goal(id: "video-social", action: .shrink, title: "For social media", detail: "1080p MP4",
                 symbol: "person.2", operation: .video(VideoSettings(maxShortSide: 1080)),
                 nameSuffix: "social", isMain: false),
            Goal(id: "video-archive", action: .shrink, title: "For keeping",
                 detail: "Same size, newer format that takes less space", symbol: "archivebox",
                 operation: .video(VideoSettings(hevc: true)), nameSuffix: "archive", isMain: false),
            Goal(id: "mov", action: .convert, title: "For Apple editing", detail: "MOV video",
                 symbol: "film", operation: .video(VideoSettings(container: .mov)), isMain: false),
            Goal(id: "rotate-right", action: .tidy, title: "Turn right", symbol: "rotate.right",
                 operation: .rotate(degrees: 90), nameSuffix: "turned", isMain: false),
            Goal(id: "rotate-left", action: .tidy, title: "Turn left", symbol: "rotate.left",
                 operation: .rotate(degrees: 270), nameSuffix: "turned", isMain: false),
        ]
        for (id, title, detail, symbol, width, height) in [
            ("square", "Make it square", "Crops the middle", "square", 1, 1),
            ("wide", "Make it widescreen", "Crops to 16 by 9", "rectangle", 16, 9),
            ("tall", "Make it upright", "For phone screens, 9 by 16", "rectangle.portrait", 9, 16),
        ] {
            goals.append(Goal(id: id, action: .tidy, title: title, detail: detail, symbol: symbol,
                              operation: .cropShape(width: width, height: height), nameSuffix: id,
                              isMain: false))
        }
        if ExternalTool.ffmpeg.isInstalled {
            goals.append(Goal(id: "sound-mp3", action: .extract, title: "Sound as MP3", symbol: "music.note",
                              operation: .audio(.mp3, small: false), isMain: false))
        }
        return goals
    }

    private static func audioGoals(_ batch: Batch, several: Bool) -> [Goal] {
        func allAre(_ ext: String) -> Bool { batch.urls.allSatisfy { $0.pathExtension.lowercased() == ext } }
        var goals: [Goal] = []
        if several {
            goals.append(Goal(id: "join", action: .combine, title: "Join into one",
                              detail: "In the order shown", symbol: "square.stack",
                              operation: .joinMedia, nameSuffix: "joined"))
        }
        if !allAre("m4a") {
            goals.append(Goal(id: "m4a", action: .convert, title: "For Apple devices", detail: "M4A audio",
                              symbol: "apple.logo", operation: .audio(.m4a, small: false)))
        }
        if !allAre("mp3") && ExternalTool.ffmpeg.isInstalled {
            goals.append(Goal(id: "mp3", action: .convert, title: "Plays everywhere", detail: "MP3 audio",
                              symbol: "music.note", operation: .audio(.mp3, small: false)))
        }
        if !allAre("wav") {
            goals.append(Goal(id: "audio-wav", action: .convert, title: "Studio quality",
                              detail: "WAV, a large file", symbol: "waveform",
                              operation: .audio(.wav, small: false)))
        }
        goals += [
            Goal(id: "audio-small", action: .shrink, title: "Smaller file", detail: "Fine for speech and email",
                 symbol: "arrow.down.right.and.arrow.up.left", operation: .audio(.m4a, small: true),
                 nameSuffix: "small"),
            Goal(id: "target", action: .shrink, title: "Fit under a size", detail: "You choose the limit",
                 symbol: "gauge.with.dots.needle.33percent", operation: .audioTargetSize,
                 nameSuffix: "smaller", interaction: .targetSize, isMain: false),
            Goal(id: "audio-safe", action: .tidy, title: "Safe to share", detail: "Removes hidden tags",
                 symbol: "lock.shield", operation: .safeToShare, nameSuffix: "safe"),
        ]
        return goals
    }

    private static func documentGoals(_ batch: Batch, several: Bool) -> [Goal] {
        let extensions = Set(batch.urls.map { url -> String in
            let ext = url.pathExtension.lowercased()
            return ext == "markdown" ? "md" : ext
        })
        func offer(_ format: DocumentFormat) -> Bool { extensions != [format.rawValue] }
        let pandoc = ExternalTool.pandoc.isInstalled

        var goals = [
            Goal(id: "doc-pdf", action: .convert, title: "Make it a PDF", detail: "Looks the same everywhere",
                 symbol: "doc.richtext", operation: .document(.pdf)),
        ]
        if several {
            goals.append(Goal(id: "doc-one", action: .combine, title: "All in one PDF",
                              detail: "In the order shown", symbol: "square.stack",
                              operation: .documentsToOnePDF, nameSuffix: "combined"))
        }
        let choices: [(DocumentFormat, String, String, String, Bool, Bool)] = [
            // format, title, detail, symbol, shown first, possible
            (.docx, "Word document", "For Microsoft Word", "doc.text", true,
             pandoc || extensions.isDisjoint(with: ["md", "epub"])),
            (.txt, "Plain text", "Words only, no styling", "doc.plaintext", true,
             pandoc || !extensions.contains("epub")),
            (.html, "Web page", "HTML file", "globe", extensions.contains("md"),
             pandoc || !extensions.contains("epub")),
            (.rtf, "Rich text", "Opens in TextEdit", "textformat", false,
             pandoc || !extensions.contains("epub")),
            (.epub, "E-book", "For Books and e-readers", "book", batch.kind == .document, pandoc),
            (.md, "Markdown", "For note apps", "number", false, pandoc),
        ]
        for (format, title, detail, symbol, main, possible) in choices where offer(format) && possible {
            goals.append(Goal(id: "doc-\(format.rawValue)", action: .convert, title: title, detail: detail,
                              symbol: symbol, operation: .document(format), isMain: main))
        }
        goals.append(Goal(id: "rename", action: .tidy, title: "Name it for me",
                          detail: "Suggests a name from the title", symbol: "character.cursor.ibeam",
                          operation: .document(.txt), interaction: .rename, isMain: several))
        return goals
    }
}
