import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What sort of thing was dropped. Decides which buttons are shown.
public enum FileKind: String, Codable, CaseIterable, Sendable {
    case image, pdf, video, audio, text, document, spreadsheet, webPage

    /// The plural, for menus: "Photos", "PDFs".
    public var label: String {
        let words = title(count: 2).dropFirst(2)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    public func title(count: Int) -> String {
        let one: String
        let many: String
        switch self {
        case .image: (one, many) = ("photo", "photos")
        case .pdf: (one, many) = ("PDF", "PDFs")
        case .video: (one, many) = ("video", "videos")
        case .audio: (one, many) = ("sound file", "sound files")
        case .text: (one, many) = ("text file", "text files")
        case .document: (one, many) = ("document", "documents")
        case .spreadsheet: (one, many) = ("spreadsheet", "spreadsheets")
        case .webPage: (one, many) = ("web page", "web pages")
        }
        return "\(count) \(count == 1 ? one : many)"
    }

    public var symbol: String {
        switch self {
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .video: return "film"
        case .audio: return "waveform"
        case .text: return "doc.plaintext"
        case .document: return "doc.text"
        case .spreadsheet: return "tablecells"
        case .webPage: return "globe"
        }
    }
}

/// Image formats the engine can write.
public enum OutputFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case jpeg, png, heic, tiff, gif, webp, pdf, avif, bmp, ico, jp2, icns, tga

    public var id: String { rawValue }

    public var displayName: String { self == .webp ? "WebP" : rawValue.uppercased() }

    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }

    public var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .tiff: return .tiff
        case .gif: return .gif
        case .webp: return .webP
        case .pdf: return .pdf
        case .avif: return UTType("public.avif") ?? .image
        case .bmp: return .bmp
        case .ico: return .ico
        case .jp2: return UTType("public.jpeg-2000") ?? .image
        case .icns: return .icns
        case .tga: return UTType("com.truevision.tga-image") ?? .image
        }
    }

    /// Whether the quality setting changes anything.
    public var isLossy: Bool {
        self == .jpeg || self == .heic || self == .webp || self == .pdf || self == .avif || self == .jp2
    }

    /// Icons have a size limit: 256 pixels for Windows icons, 512 for Mac icons.
    public var largestSide: Int? { self == .ico ? 256 : self == .icns ? 512 : nil }

    /// Icons must be square.
    public var isIcon: Bool { self == .ico || self == .icns }

    /// WebP needs an extra tool, and AVIF a newer Mac, so each is only offered when possible.
    public static var available: [OutputFormat] {
        allCases.filter { format in
            switch format {
            case .webp: return ExternalTool.cwebp.isInstalled
            case .avif, .jp2, .icns, .tga: return writable.contains(format.type.identifier)
            default: return true
            }
        }
    }

    private static let writable = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
}

public struct ConversionSettings: Equatable, Codable, Sendable {
    public var format: OutputFormat
    /// 0 to 1. Only used by lossy formats.
    public var quality: Double
    /// Longest side in pixels. nil keeps the original size.
    public var maxPixelSize: Int?
    /// Leaves out location, camera details and other hidden information.
    public var removeDetails: Bool

    public init(format: OutputFormat, quality: Double = 0.9, maxPixelSize: Int? = nil,
                removeDetails: Bool = false) {
        self.format = format
        self.quality = quality
        self.maxPixelSize = maxPixelSize
        self.removeDetails = removeDetails
    }
}

public enum DocumentFormat: String, Codable, CaseIterable, Sendable {
    case pdf, txt, rtf, html, docx, epub, md, odt, pptx
    // Tables.
    case xlsx, csv, tsv, json

    public var displayName: String { rawValue.uppercased() }

    /// Only Pandoc can make these.
    var needsPandoc: Bool { self == .epub || self == .md || self == .pptx }
}

public enum AudioFormat: String, Codable, CaseIterable, Sendable {
    case m4a, wav, mp3, flac, aiff, opus, aac, ogg, alac, caf, wma

    public var displayName: String { rawValue.uppercased() }

    /// Apple Lossless is kept in an .m4a file.
    public var fileExtension: String { self == .alac ? "m4a" : rawValue }

    /// Everything but M4A, WAV and AIFF is made by FFmpeg.
    public var needsFFmpeg: Bool { ![.m4a, .wav, .aiff].contains(self) }

    /// Other endings for the same type. (An .m4a may hold ALAC, but usually doesn't.)
    func matches(_ ext: String) -> Bool { ext == rawValue || (self == .aiff && ext == "aif") }
}

public struct VideoSettings: Equatable, Codable, Sendable {
    /// MKV, WebM and AVI are made by FFmpeg.
    public enum Container: String, Codable, Sendable { case mp4, mov, mkv, webm, avi }
    public var container: Container
    /// Short side in pixels, e.g. 720. nil keeps the original size.
    public var maxShortSide: Int?
    /// HEVC makes smaller files that older devices may not play.
    public var hevc: Bool
    /// Squeeze under this many bytes.
    public var targetBytes: Int?

    public init(container: Container = .mp4, maxShortSide: Int? = nil, hevc: Bool = false,
                targetBytes: Int? = nil) {
        self.container = container
        self.maxShortSide = maxShortSide
        self.hevc = hevc
        self.targetBytes = targetBytes
    }
}

/// Everything the engine knows how to do.
public enum Operation: Equatable, Codable, Sendable {
    // Photos
    case image(ConversionSettings)
    case imageTargetSize
    case imagesToOnePDF
    case rotate(degrees: Int)
    case cropShape(width: Int, height: Int)
    case scan(combined: Bool)
    case copyText
    /// Reads the words in a photo and saves them as a document.
    case readWords(DocumentFormat)
    // Any kind
    case safeToShare
    // Web pages
    case webPDF
    case webText
    // PDF
    case pdfMerge
    case pdfSplit
    case pdfExtractPages
    case pdfShrink(strong: Bool)
    case pdfTargetSize
    case pdfToImages(OutputFormat)
    case pdfToText
    case pdfSearchable
    case pdfUnlock
    // Text and documents
    case document(DocumentFormat)
    case documentsToOnePDF
    /// Documents, spreadsheets and web pages as one picture per page.
    case pagesAsImages(OutputFormat)
    // Video and sound
    case video(VideoSettings)
    case videoToGIF
    /// A WebP that moves, like a GIF but smaller.
    case videoToWebP
    /// One picture from the middle of the video.
    case videoFrame(OutputFormat)
    case audio(AudioFormat, small: Bool)
    case audioTargetSize
    case joinMedia

    /// All the files become one new file.
    public var combinesAll: Bool {
        switch self {
        case .imagesToOnePDF, .pdfMerge, .documentsToOnePDF, .joinMedia: return true
        case .scan(let combined): return combined
        default: return false
        }
    }
}

/// Extra information some buttons ask for before they can run.
public enum Interaction: String, Codable, Sendable {
    case none
    case pageRange
    case targetSize
    /// Opens the screen that suggests new names.
    case rename
    /// Opens the editor for hiding private parts.
    case redact
    /// Opens the editor for cropping.
    case crop
}

public enum MainAction: String, CaseIterable, Codable, Sendable {
    case convert = "Convert"
    case shrink = "Shrink"
    case combine = "Combine"
    case extract = "Extract"
    case tidy = "Tidy up"
}

/// One big button, or one wheel slice.
public struct Goal: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let action: MainAction
    public let title: String
    public let detail: String
    /// SF Symbol name.
    public let symbol: String
    public let operation: Operation
    /// Added to the new file's name, e.g. "Beach (email).jpg".
    public let nameSuffix: String?
    public let interaction: Interaction
    /// Shown straight away. Others sit behind "More options".
    public let isMain: Bool

    public init(id: String, action: MainAction, title: String, detail: String = "",
                symbol: String = "doc", operation: Operation, nameSuffix: String? = nil,
                interaction: Interaction = .none, isMain: Bool = true) {
        self.id = id
        self.action = action
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.operation = operation
        self.nameSuffix = nameSuffix
        self.interaction = interaction
        self.isMain = isMain
    }
}

/// A group of same-kind inputs, ready to be processed together.
public struct Batch: Equatable, Sendable {
    public let kind: FileKind
    public let urls: [URL]

    public init(kind: FileKind, urls: [URL]) {
        self.kind = kind
        self.urls = urls
    }
}

/// Answers to the questions some buttons ask, plus where to save.
public struct RunOptions: Sendable {
    public var password: String?
    /// Such as "1-3, 5".
    public var pageRange: String
    public var targetBytes: Int?
    /// Save here and not beside the original.
    public var outputFolder: URL?
    /// Where PDFs of web addresses go, as they have no original. Default: Downloads.
    public var webOutputFolder: URL?

    public init(password: String? = nil, pageRange: String = "", targetBytes: Int? = nil,
                outputFolder: URL? = nil, webOutputFolder: URL? = nil) {
        self.password = password
        self.pageRange = pageRange
        self.targetBytes = targetBytes
        self.outputFolder = outputFolder
        self.webOutputFolder = webOutputFolder
    }
}

public enum Outcome: Equatable, Sendable {
    /// One or more new files (or a folder of them).
    case saved([URL], note: String? = nil)
    /// Nothing needed doing, with the reason.
    case skipped(String)
    case failed(String)
    /// The file is locked. Run again with a password.
    case needsPassword(String)
}

public struct FileResult: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let input: URL
    public let outcome: Outcome

    public init(input: URL, outcome: Outcome) {
        self.input = input
        self.outcome = outcome
    }

    public var savedFiles: [URL] {
        if case .saved(let urls, _) = outcome { return urls }
        return []
    }
}

/// Errors whose messages are written for a non-technical person.
public enum ConversionError: LocalizedError, Equatable {
    case nothingDropped
    case emptyFolder
    case unsupported(String)
    case mixedKinds
    case missing(String)
    case unreadable(String)
    case cannotWrite
    case readOnlyFolder
    case badAddress
    case pageFailed(String)
    case passwordNeeded(String)
    case wrongPassword
    case badPageRange(Int)
    case noText(String)
    case noSound(String)
    case tooBigForTarget
    case needsTool(String)
    case toolFailed(String)
    case mediaFailed(String)

    public var errorDescription: String? {
        switch self {
        case .nothingDropped:
            return "There was nothing to open. Try dropping the file again."
        case .emptyFolder:
            return "That folder has no files I can work with."
        case .unsupported(let name):
            return "I can't work with “\(name)” yet."
        case .mixedKinds:
            return "Please drop one type of file at a time."
        case .missing(let name):
            return "I can't find “\(name)”. It may have been moved or deleted."
        case .unreadable(let name):
            return "“\(name)” looks damaged, so I couldn't open it."
        case .cannotWrite:
            return "The new file couldn't be saved. Check there's enough free space and try again."
        case .readOnlyFolder:
            return "I'm not allowed to save in that folder. Copy the file to your Desktop and try again."
        case .badAddress:
            return "That doesn't look like a web address. It should be something like example.com."
        case .pageFailed(let reason):
            return "That web page couldn't be opened. \(reason)"
        case .passwordNeeded(let name):
            return "“\(name)” is password-protected. Type the password to carry on."
        case .wrongPassword:
            return "That password didn't work. Check it and try again."
        case .badPageRange(let count):
            return "I didn't understand those page numbers. This file has pages 1 to \(count). Try something like 1-3, 5."
        case .noText(let name):
            return "I couldn't find any words in “\(name)”."
        case .noSound(let name):
            return "“\(name)” has no sound."
        case .tooBigForTarget:
            return "I couldn't get it that small. Try a bigger size limit."
        case .needsTool(let tool):
            return "This needs an extra free tool called \(tool), which isn't installed on this Mac."
        case .toolFailed(let name):
            return "“\(name)” couldn't be converted. It may be damaged or an unusual type."
        case .mediaFailed(let name):
            return "“\(name)” couldn't be processed. It may be damaged or protected."
        }
    }
}
