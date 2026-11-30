import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Page sizes in points (1/72 inch).
enum PaperSize {
    static let a4 = CGSize(width: 595.28, height: 841.89)
}

/// A line of text and where it sits on a page, as fractions from the bottom left.
public struct TextLine: Equatable, Sendable {
    public let text: String
    public let box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// Builds a PDF page by page.
final class PDFWriter {
    let context: CGContext
    private let url: URL
    private var pages = 0

    init(_ url: URL) throws {
        guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else {
            throw ConversionError.cannotWrite
        }
        self.context = context
        self.url = url
    }

    func addPage(_ size: CGSize, draw: (CGContext, CGRect) throws -> Void) rethrows {
        var box = CGRect(origin: .zero, size: size)
        let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        context.beginPDFPage([kCGPDFContextMediaBox: data] as CFDictionary)
        context.saveGState()
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(box)
        context.restoreGState()
        defer { context.endPDFPage(); pages += 1 }
        try draw(context, box)
    }

    /// An A4 page with the picture fitted inside the margins.
    /// - Parameter text: words to lay invisibly over the picture, so they can be selected.
    func addImagePage(_ image: CGImage, quality: Double, margin: CGFloat = 24,
                      text: [TextLine] = []) throws {
        let wide = image.width > image.height
        let paper = PaperSize.a4
        let size = wide ? CGSize(width: paper.height, height: paper.width) : paper
        let area = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin)
        let scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
        let picture = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let frame = CGRect(x: (size.width - picture.width) / 2, y: (size.height - picture.height) / 2,
                           width: picture.width, height: picture.height)
        try addPage(size, image: image, in: frame, quality: quality, text: text)
    }

    func addPage(_ size: CGSize, image: CGImage, in frame: CGRect, quality: Double,
                 text: [TextLine] = []) throws {
        // Storing the picture as JPEG keeps the PDF a sensible size.
        let compressed = try Self.jpeg(ImageConverter.flattened(image), quality: quality)
        addPage(size) { context, _ in
            context.draw(compressed, in: frame)
            for line in text {
                drawInvisible(line.text, in: CGRect(
                    x: frame.minX + line.box.minX * frame.width,
                    y: frame.minY + line.box.minY * frame.height,
                    width: line.box.width * frame.width,
                    height: line.box.height * frame.height))
            }
        }
    }

    /// Text that can be selected and searched but isn't seen.
    func drawInvisible(_ text: String, in box: CGRect) {
        guard box.width > 0, box.height > 0, !text.isEmpty else { return }
        let font = CTFontCreateWithName("Helvetica" as CFString, box.height * 0.85, nil)
        let string = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ])
        let line = CTLineCreateWithAttributedString(string)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        guard width > 0 else { return }
        context.saveGState()
        context.setTextDrawingMode(.invisible)
        context.translateBy(x: box.minX, y: box.minY + box.height * 0.18)
        // Stretches the words to match the width on the page.
        context.scaleBy(x: box.width / CGFloat(width), y: 1)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    func finish() throws {
        context.closePDF()
        guard pages > 0, OutputFile.size(of: url) > 0 else { throw ConversionError.cannotWrite }
    }

    static func jpeg(_ image: CGImage, quality: Double) throws -> CGImage {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ConversionError.cannotWrite
        }
        CGImageDestinationAddImage(destination, image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let provider = CGDataProvider(data: data),
              let result = CGImage(jpegDataProviderSource: provider, decode: nil,
                                   shouldInterpolate: true, intent: .defaultIntent) else {
            throw ConversionError.cannotWrite
        }
        return result
    }
}
