import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Vision

/// Reading words in pictures, on this Mac only.
public enum OCR {

    static func observations(in image: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if #available(macOS 13.0, *) {
            request.automaticallyDetectsLanguage = true
        }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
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
