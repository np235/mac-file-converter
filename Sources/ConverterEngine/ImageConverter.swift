import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Image work using Apple's Image I/O.
enum ImageConverter {

    static func convert(_ input: URL, to output: URL, settings: ConversionSettings) throws {
        let name = input.lastPathComponent
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw ConversionError.unreadable(name)
        }
        let sourceType = CGImageSourceGetType(source) as String?
        let frameCount = CGImageSourceGetCount(source)

        switch settings.format {
        case .pdf:
            // A multi-page TIFF keeps all its pages. Animations use the first frame.
            let pages = sourceType == UTType.tiff.identifier ? frameCount : 1
            try writePDF(source, pages: pages, to: output, settings: settings, name: name)
        case .gif where sourceType == UTType.gif.identifier:
            try writeImage(source, frames: frameCount, to: output, settings: settings, name: name)
        case .tiff where sourceType == UTType.tiff.identifier:
            try writeImage(source, frames: frameCount, to: output, settings: settings, name: name)
        default:
            try writeImage(source, frames: 1, to: output, settings: settings, name: name)
        }
    }

    /// Decodes one frame, turned the right way up and resized if asked.
    private static func decode(_ source: CGImageSource, index: Int,
                               maxPixelSize: Int?, name: String) throws -> CGImage {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let longest = max(width, height)
        guard longest > 0 else { throw ConversionError.unreadable(name) }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // Applies the camera's rotation flag to the pixels.
            kCGImageSourceCreateThumbnailWithTransform: true,
            // Never enlarges.
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixelSize ?? longest, longest),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            throw ConversionError.unreadable(name)
        }
        return image
    }

    private static func writeImage(_ source: CGImageSource, frames: Int, to output: URL,
                                   settings: ConversionSettings, name: String) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, settings.format.type.identifier as CFString, frames, nil) else {
            throw ConversionError.cannotWrite
        }

        // Keeps settings such as "loop forever" on animated GIFs.
        if settings.format == .gif,
           let container = CGImageSourceCopyProperties(source, nil) {
            CGImageDestinationSetProperties(destination, container)
        }

        for index in 0..<frames {
            var image = try decode(source, index: index,
                                   maxPixelSize: settings.maxPixelSize, name: name)
            if settings.format == .jpeg {
                // JPEG has no transparency, so see-through areas become white.
                image = try flattened(image)
            }

            var properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil)
                as? [CFString: Any] ?? [:]
            // The pixels are already upright.
            properties[kCGImagePropertyOrientation] = 1
            if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                properties[kCGImagePropertyTIFFDictionary] = tiff
            }
            if settings.format.isLossy {
                properties[kCGImageDestinationLossyCompressionQuality] = settings.quality
            }
            if settings.format == .tiff {
                var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
                tiff[kCGImagePropertyTIFFCompression] = 5   // LZW, lossless
                properties[kCGImagePropertyTIFFDictionary] = tiff
            }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else { throw ConversionError.cannotWrite }
    }

    /// Places each image on an A4 page, landscape for wide images.
    private static func writePDF(_ source: CGImageSource, pages: Int, to output: URL,
                                 settings: ConversionSettings, name: String) throws {
        guard let context = CGContext(output as CFURL, mediaBox: nil, nil) else {
            throw ConversionError.cannotWrite
        }
        for index in 0..<pages {
            let image = try flattened(decode(source, index: index,
                                             maxPixelSize: settings.maxPixelSize, name: name))
            // Storing the page picture as JPEG keeps the PDF a sensible size.
            let compressed = try jpegImage(from: image, quality: settings.quality)

            let wide = image.width > image.height
            let page = CGRect(x: 0, y: 0,
                              width: wide ? PaperSize.a4.height : PaperSize.a4.width,
                              height: wide ? PaperSize.a4.width : PaperSize.a4.height)
            let area = page.insetBy(dx: 24, dy: 24)
            let scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale,
                              height: CGFloat(image.height) * scale)
            let frame = CGRect(x: page.midX - size.width / 2, y: page.midY - size.height / 2,
                               width: size.width, height: size.height)

            var box = page
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(page)
            context.draw(compressed, in: frame)
            context.endPDFPage()
        }
        context.closePDF()
        guard OutputFile.size(of: output) > 0 else { throw ConversionError.cannotWrite }
    }

    private static func flattened(_ image: CGImage) throws -> CGImage {
        let opaque: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
        if opaque.contains(image.alphaInfo), image.colorSpace?.model == .rgb,
           image.bitsPerComponent == 8 {
            return image
        }
        // Keep wide-colour photos (Display P3) in their own colour space.
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? sRGB
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)

        func context(in space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: image.width, height: image.height,
                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        }
        guard let canvas = context(in: space) ?? context(in: sRGB) else {
            throw ConversionError.cannotWrite
        }
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(bounds)
        canvas.draw(image, in: bounds)
        guard let result = canvas.makeImage() else { throw ConversionError.cannotWrite }
        return result
    }

    private static func jpegImage(from image: CGImage, quality: Double) throws -> CGImage {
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

/// Page sizes in points (1/72 inch).
enum PaperSize {
    static let a4 = CGSize(width: 595.28, height: 841.89)
}
