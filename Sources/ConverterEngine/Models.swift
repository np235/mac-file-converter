import Foundation
import UniformTypeIdentifiers

/// What sort of thing was dropped. Decides which buttons are shown.
public enum FileKind: Equatable {
    case image
    case webPage   // a local .html file or a web address
}

/// Formats the engine can write.
public enum OutputFormat: String, CaseIterable, Identifiable {
    case jpeg, png, heic, tiff, gif, pdf

    public var id: String { rawValue }

    public var displayName: String { rawValue.uppercased() }

    public var fileExtension: String {
        self == .jpeg ? "jpg" : rawValue
    }

    public var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .tiff: return .tiff
        case .gif: return .gif
        case .pdf: return .pdf
        }
    }

    /// Whether the quality setting changes anything.
    public var isLossy: Bool {
        self == .jpeg || self == .heic || self == .pdf
    }
}

public struct ConversionSettings: Equatable {
    public var format: OutputFormat
    /// 0 to 1. Only used by lossy formats.
    public var quality: Double
    /// Longest side in pixels. nil keeps the original size.
    public var maxPixelSize: Int?

    public init(format: OutputFormat, quality: Double = 0.9, maxPixelSize: Int? = nil) {
        self.format = format
        self.quality = quality
        self.maxPixelSize = maxPixelSize
    }
}

/// The four main actions. Combine and Extract arrive with PDF support.
public enum MainAction: String, CaseIterable {
    case convert = "Convert"
    case shrink = "Shrink"
}

/// One big button (or, later, one wheel slice).
public struct Goal: Identifiable, Equatable {
    public let id: String
    public let action: MainAction
    public let title: String
    public let detail: String
    /// SF Symbol name.
    public let symbol: String
    public let settings: ConversionSettings
    /// Added to the new file's name, e.g. "Beach (email).jpg".
    public let nameSuffix: String?

    public init(id: String, action: MainAction, title: String, detail: String,
                symbol: String, settings: ConversionSettings, nameSuffix: String? = nil) {
        self.id = id
        self.action = action
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.settings = settings
        self.nameSuffix = nameSuffix
    }
}

/// A group of same-kind inputs, ready to be processed together.
public struct Batch: Equatable {
    public let kind: FileKind
    public let urls: [URL]
}

public enum Outcome: Equatable {
    case saved(URL)
    /// Nothing needed doing, with the reason.
    case skipped(String)
    case failed(String)
}

public struct FileResult: Identifiable, Equatable {
    public let id = UUID()
    public let input: URL
    public let outcome: Outcome
}

/// Errors whose messages are written for a non-technical person.
public enum ConversionError: LocalizedError, Equatable {
    case nothingDropped
    case folder
    case unsupported(String)
    case mixedKinds
    case missing(String)
    case unreadable(String)
    case cannotWrite
    case readOnlyFolder
    case badAddress
    case pageFailed(String)

    public var errorDescription: String? {
        switch self {
        case .nothingDropped:
            return "There was nothing to open. Try dropping the file again."
        case .folder:
            return "Folders aren't supported yet. Open the folder and drop the files inside it."
        case .unsupported(let name):
            return "I can't work with “\(name)” yet. Try a photo or a web page."
        case .mixedKinds:
            return "Please drop photos and web pages separately."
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
        }
    }
}
