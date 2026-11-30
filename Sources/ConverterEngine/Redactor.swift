import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import PDFKit
import Vision

/// An area to hide.
public struct HiddenArea: Identifiable, Equatable, Sendable {
    public enum Style: String, CaseIterable, Sendable {
        case blackOut, blur
    }
    public let id: UUID
    /// Page number counting from 0. Photos only have page 0.
    public var page: Int
    /// Fractions of the page, measured from the top left.
    public var rect: CGRect
    public var style: Style

    public init(page: Int, rect: CGRect, style: Style = .blackOut) {
        id = UUID()
        self.page = page
        self.rect = rect
        self.style = style
    }
}

/// Hides private parts of photos and PDFs for good.
public enum Redactor {

    public static func pageCount(of url: URL, kind: FileKind, password: String?) throws -> Int {
        kind == .pdf ? try PDFTools.open(url, password: password).pageCount : 1
    }

    /// A picture of one page, for the editor.
    public static func preview(of url: URL, kind: FileKind, page: Int, password: String?) throws -> CGImage {
        if kind == .pdf {
            let document = try PDFTools.open(url, password: password)
            guard let pdfPage = document.page(at: page) else {
                throw ConversionError.unreadable(url.lastPathComponent)
            }
            return try PDFTools.render(pdfPage, dpi: 144)
        }
        return try ImageConverter.load(url, maxPixelSize: 2400)
    }

    // MARK: - Finding private details

    /// Looks for emails, phone numbers, addresses, and long numbers such as cards or accounts.
    public static func suggestAreas(in image: CGImage, page: Int) throws -> [HiddenArea] {
        var areas: [HiddenArea] = []
        for observation in try OCR.observations(in: image) {
            guard let candidate = observation.topCandidates(1).first else { continue }
            for range in privateRanges(in: candidate.string) {
                guard let box = try? candidate.boundingBox(for: range)?.boundingBox else { continue }
                // Vision measures from the bottom. Add a little padding.
                let flipped = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
                    .insetBy(dx: -0.004, dy: -box.height * 0.15)
                    .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                areas.append(HiddenArea(page: page, rect: flipped))
            }
        }
        return areas
    }

    static func privateRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        let all = NSRange(text.startIndex..., in: text)
        let patterns = [
            #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#,      // email
            #"(?:\d[ -]?){7,18}\d"#,                          // card, account, tax file, licence
            #"\+?\(?\d{2,4}\)?[ -]?\d{3,4}[ -]?\d{3,4}"#,     // phone
        ]
        for pattern in patterns {
            let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            regex?.enumerateMatches(in: text, range: all) { match, _, _ in
                if let match, let range = Range(match.range, in: text) { ranges.append(range) }
            }
        }
        let types: NSTextCheckingResult.CheckingType = [.phoneNumber, .address]
        let detector = try? NSDataDetector(types: types.rawValue)
        detector?.enumerateMatches(in: text, range: all) { match, _, _ in
            if let match, let range = Range(match.range, in: text) { ranges.append(range) }
        }
        // Join overlapping finds.
        var merged: [Range<String.Index>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    // MARK: - Hiding

    /// Paints over the areas. The covered pixels are gone from the result.
    static func hide(_ areas: [HiddenArea], on image: CGImage) throws -> CGImage {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let canvas = try ImageConverter.bitmap(width: image.width, height: image.height, like: image)
        canvas.draw(image, in: bounds)

        for area in areas {
            let rect = CGRect(x: area.rect.minX * bounds.width,
                              y: (1 - area.rect.maxY) * bounds.height,
                              width: area.rect.width * bounds.width,
                              height: area.rect.height * bounds.height).integral.intersection(bounds)
            guard rect.width >= 1, rect.height >= 1 else { continue }
            if area.style == .blur, let blurred = mosaic(image, rect) {
                canvas.draw(blurred, in: rect)
            } else {
                canvas.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                canvas.fill(rect)
            }
        }
        guard let result = canvas.makeImage() else { throw ConversionError.cannotWrite }
        return result
    }

    /// Very coarse blocks, so letters can't be recovered.
    private static func mosaic(_ image: CGImage, _ rect: CGRect) -> CGImage? {
        let whole = CIImage(cgImage: image)
        let filter = CIFilter.pixellate()
        filter.inputImage = whole.cropped(to: rect).clampedToExtent()
        filter.center = CGPoint(x: rect.midX, y: rect.midY)
        filter.scale = Float(max(12, min(rect.width, rect.height) * 0.75))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = filter.outputImage?.clampedToExtent()
        blur.radius = filter.scale / 4
        guard let output = blur.outputImage else { return nil }
        return CIContext().createCGImage(output, from: rect)
    }

    /// Saves a copy with the areas hidden and all hidden details removed.
    /// PDF pages become pictures, so no covered words survive underneath.
    @MainActor
    public static func save(_ url: URL, kind: FileKind, areas: [HiddenArea],
                            password: String? = nil) async -> FileResult {
        do {
            let saved = try await Task.detached(priority: .userInitiated) {
                let work = try OutputFile.workFolder()
                defer { OutputFile.discard(work) }
                let output: URL
                if kind == .pdf {
                    output = work.appendingPathComponent("safe.pdf")
                    let document = try PDFTools.open(url, password: password)
                    let writer = try PDFWriter(output)
                    for index in 0..<document.pageCount {
                        guard let page = document.page(at: index) else { continue }
                        try autoreleasepool {
                            let size = PDFTools.displaySize(page)
                            let picture = try hide(areas.filter { $0.page == index },
                                                   on: PDFTools.render(page, dpi: 180))
                            try writer.addPage(size, image: picture,
                                               in: CGRect(origin: .zero, size: size), quality: 0.8)
                        }
                    }
                    try writer.finish()
                } else {
                    let format = ImageConverter.keepFormat(for: url)
                    output = work.appendingPathComponent("safe.\(format.fileExtension)")
                    let picture = try hide(areas, on: ImageConverter.load(url))
                    try ImageConverter.write(picture, to: output, format: format)
                }
                return try OutputFile.move(output, into: url.deletingLastPathComponent(),
                                           name: url.deletingPathExtension().lastPathComponent + " (safe)")
            }.value
            return FileResult(input: url, outcome: .saved([saved]))
        } catch {
            return FileResult(input: url, outcome: .failed(error.localizedDescription))
        }
    }

    /// Saves a copy showing only the chosen area of a photo.
    @MainActor
    public static func crop(_ url: URL, to area: CGRect) async -> FileResult {
        do {
            let saved = try await Task.detached(priority: .userInitiated) {
                let work = try OutputFile.workFolder()
                defer { OutputFile.discard(work) }
                let format = ImageConverter.keepFormat(for: url)
                let output = work.appendingPathComponent("crop.\(format.fileExtension)")
                let picture = try ImageConverter.cropped(ImageConverter.load(url), to: area)
                try ImageConverter.write(picture, to: output, format: format)
                return try OutputFile.move(output, into: url.deletingLastPathComponent(),
                                           name: url.deletingPathExtension().lastPathComponent + " (cropped)")
            }.value
            return FileResult(input: url, outcome: .saved([saved]))
        } catch {
            return FileResult(input: url, outcome: .failed(error.localizedDescription))
        }
    }
}
