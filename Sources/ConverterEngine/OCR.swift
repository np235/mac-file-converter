import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Vision

/// Reading words in pictures, on this Mac only.
public enum OCR {

    static func observations(in image: CGImage) throws -> [VNRecognizedTextObservation] {
        // Language correction and detection read better, but they need a language download
        // from Apple. While macOS is fetching it they never answer, so wait a while, then
        // read without them. After a wait, skip them for a few minutes.
        if languages.worthTrying, let found = try recognise(image, languages: true, within: 20) {
            languages.worked()
            return found
        }
        if languages.worthTrying { languages.failed() }
        return try recognise(image, languages: false, within: nil) ?? []
    }

    /// Text in the picture, or nil if there was no answer within `seconds`.
    private static func recognise(_ image: CGImage, languages: Bool,
                                  within seconds: Double?) throws -> [VNRecognizedTextObservation]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = languages
        if #available(macOS 13.0, *) {
            request.automaticallyDetectsLanguage = languages
        }
        guard let seconds else {
            try VNImageRequestHandler(cgImage: image).perform([request])
            return request.results ?? []
        }
        let answer = Answer()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try VNImageRequestHandler(cgImage: image).perform([request])
                answer.finish(.success(request.results ?? []))
            } catch {
                answer.finish(.failure(error))
            }
        }
        guard answer.wait(seconds) else {
            request.cancel()
            return nil
        }
        return try answer.result?.get()
    }

    /// Whether the language options answered lately.
    private static let languages = LanguageOptions()

    private final class LanguageOptions: @unchecked Sendable {
        private let lock = NSLock()
        private var failedAt: Date?

        var worthTrying: Bool {
            lock.withLock { failedAt.map { Date().timeIntervalSince($0) > 300 } ?? true }
        }
        func worked() { lock.withLock { failedAt = nil } }
        func failed() { lock.withLock { failedAt = Date() } }
    }

    /// One answer from another thread.
    private final class Answer: @unchecked Sendable {
        private let done = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var stored: Result<[VNRecognizedTextObservation], Error>?

        var result: Result<[VNRecognizedTextObservation], Error>? { lock.withLock { stored } }

        func finish(_ result: Result<[VNRecognizedTextObservation], Error>) {
            lock.withLock { stored = result }
            done.signal()
        }

        func wait(_ seconds: Double) -> Bool { done.wait(timeout: .now() + seconds) == .success }
    }

    /// Lines of text, top to bottom.
    public static func lines(in image: CGImage) throws -> [TextLine] {
        try observations(in: image)
            .compactMap { observation in
                observation.topCandidates(1).first.map {
                    TextLine(text: $0.string, box: observation.boundingBox)
                }
            }
            .sorted { a, b in
                // Same row: left to right. Otherwise higher first.
                abs(a.box.midY - b.box.midY) < min(a.box.height, b.box.height) / 2
                    ? a.box.minX < b.box.minX
                    : a.box.midY > b.box.midY
            }
    }
}

/// Turns a photo of a document into a flat, clean page.
enum Scanner {

    /// Finds the paper in the photo, straightens it and brightens it.
    /// - Returns: the page, and whether paper edges were found.
    static func clean(_ image: CGImage) throws -> (CGImage, Bool) {
        let request = VNDetectDocumentSegmentationRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])

        var picture = CIImage(cgImage: image)
        var found = false
        if let paper = request.results?.first, paper.confidence > 0.6,
           area(of: paper) > 0.15 {
            let size = picture.extent.size
            func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
            let straighten = CIFilter.perspectiveCorrection()
            straighten.inputImage = picture
            straighten.topLeft = point(paper.topLeft)
            straighten.topRight = point(paper.topRight)
            straighten.bottomLeft = point(paper.bottomLeft)
            straighten.bottomRight = point(paper.bottomRight)
            if let output = straighten.outputImage {
                picture = output
                found = true
            }
        }

        // Evens out shadows and makes the paper white.
        let enhance = CIFilter.documentEnhancer()
        enhance.inputImage = picture
        enhance.amount = 1
        picture = enhance.outputImage ?? picture

        guard let result = CIContext().createCGImage(picture, from: picture.extent.integral) else {
            throw ConversionError.cannotWrite
        }
        return (result, found)
    }

    private static func area(of r: VNRectangleObservation) -> CGFloat {
        let p = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft]
        // Shoelace formula.
        let sum = (0..<4).reduce(CGFloat(0)) { total, i in
            let a = p[i], b = p[(i + 1) % 4]
            return total + a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// One searchable PDF page per photo.
    /// - Returns: how many photos had no paper edges (kept whole).
    static func pdf(from inputs: [URL], to output: URL) throws -> Int {
        let writer = try PDFWriter(output)
        var uncropped = 0
        for input in inputs {
            try Task.checkCancellation()
            try autoreleasepool {
                let (page, found) = try clean(ImageConverter.load(input, maxPixelSize: 3000))
                if !found { uncropped += 1 }
                try writer.addImagePage(page, quality: 0.75, margin: 0, text: OCR.lines(in: page))
            }
        }
        try writer.finish()
        return uncropped
    }
}
