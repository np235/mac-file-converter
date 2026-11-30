import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Image work using Apple's Image I/O.
enum ImageConverter {

    static func open(_ input: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw ConversionError.unreadable(input.lastPathComponent)
        }
        return source
    }

    static func convert(_ input: URL, to output: URL, settings: ConversionSettings) async throws {
        let name = input.lastPathComponent
        let source = try open(input)
        let sourceType = CGImageSourceGetType(source) as String?
        let frameCount = CGImageSourceGetCount(source)

        switch settings.format {
        case .pdf:
            try writePDF([input], to: output, settings: settings)
        case .webp:
            // Apple can't write WebP, so go through PNG and the cwebp tool.
            let png = output.deletingPathExtension().appendingPathExtension("png")
            var step = settings
            step.format = .png
            try writeImage(source, frames: 1, to: png, settings: step, name: name)
            defer { try? FileManager.default.removeItem(at: png) }
            try await ExternalTool.cwebp.run(
                ["-quiet", "-q", "\(Int(settings.quality * 100))", "-metadata",
                 settings.removeDetails ? "none" : "all", png.path, "-o", output.path],
                inputName: name)
        case .gif where sourceType == UTType.gif.identifier:
            try writeImage(source, frames: frameCount, to: output, settings: settings, name: name)
        case .tiff where sourceType == UTType.tiff.identifier:
            try writeImage(source, frames: frameCount, to: output, settings: settings, name: name)
        default:
            try writeImage(source, frames: 1, to: output, settings: settings, name: name)
        }
    }

    /// Decodes one frame, turned the right way up and resized if asked.
    static func decode(_ source: CGImageSource, index: Int = 0,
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

    static func load(_ url: URL, maxPixelSize: Int? = nil) throws -> CGImage {
        try decode(open(url), maxPixelSize: maxPixelSize, name: url.lastPathComponent)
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

            let original = CGImageSourceCopyPropertiesAtIndex(source, index, nil)
                as? [CFString: Any] ?? [:]
            var properties = settings.removeDetails ? [:] : original
            if settings.removeDetails {
                // Animation timing isn't private and must be kept.
                properties[kCGImagePropertyGIFDictionary] = original[kCGImagePropertyGIFDictionary]
            }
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

    /// Writes already-prepared pixels. Nothing from the original file comes along.
    static func write(_ image: CGImage, to output: URL, format: OutputFormat,
                      quality: Double = 0.92) throws {
        let pixels = format == .jpeg ? try flattened(image) : image
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw ConversionError.cannotWrite
        }
        let options = format.isLossy
            ? [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary : nil
        CGImageDestinationAddImage(destination, pixels, options)
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.cannotWrite }
    }

    /// A format Image I/O can write, matching the input where possible.
    static func keepFormat(for url: URL) -> OutputFormat {
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        return [OutputFormat.jpeg, .png, .heic, .tiff]
            .first { type?.conforms(to: $0.type) == true } ?? .jpeg
    }

    /// Places each image on an A4 page, landscape for wide images.
    /// A multi-page TIFF keeps all its pages. Animations use the first frame.
    static func writePDF(_ inputs: [URL], to output: URL, settings: ConversionSettings) throws {
        let writer = try PDFWriter(output)
        for input in inputs {
            try Task.checkCancellation()
            let source = try open(input)
            let isTIFF = CGImageSourceGetType(source) as String? == UTType.tiff.identifier
            for index in 0..<(isTIFF ? CGImageSourceGetCount(source) : 1) {
                let image = try decode(source, index: index, maxPixelSize: settings.maxPixelSize,
                                       name: input.lastPathComponent)
                try writer.addImagePage(image, quality: settings.quality)
            }
        }
        try writer.finish()
    }

    // MARK: - Rotate and crop

    static func rotated(_ image: CGImage, degrees: Int) throws -> CGImage {
        let turn = ((degrees % 360) + 360) % 360
        let swaps = turn == 90 || turn == 270
        let width = swaps ? image.height : image.width
        let height = swaps ? image.width : image.height
        let canvas = try bitmap(width: width, height: height, like: image)
        canvas.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        // Positive degrees turn clockwise.
        canvas.rotate(by: -CGFloat(turn) * .pi / 180)
        canvas.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                      width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let result = canvas.makeImage() else { throw ConversionError.cannotWrite }
        return result
    }

    /// - Parameter area: 0 to 1, measured from the top left.
    static func cropped(_ image: CGImage, to area: CGRect) throws -> CGImage {
        let pixels = CGRect(x: area.minX * CGFloat(image.width), y: area.minY * CGFloat(image.height),
                            width: area.width * CGFloat(image.width),
                            height: area.height * CGFloat(image.height)).integral
        guard let result = image.cropping(to: pixels) else { throw ConversionError.cannotWrite }
        return result
    }

    /// The biggest centred area with the given shape.
    static func centredArea(imageWidth: Int, imageHeight: Int, shape: CGSize) -> CGRect {
        let imageRatio = CGFloat(imageWidth) / CGFloat(imageHeight)
        let wanted = shape.width / shape.height
        if imageRatio > wanted {
            let width = wanted / imageRatio
            return CGRect(x: (1 - width) / 2, y: 0, width: width, height: 1)
        }
        let height = imageRatio / wanted
        return CGRect(x: 0, y: (1 - height) / 2, width: 1, height: height)
    }

    // MARK: - Size limit

    /// Saves a JPEG no bigger than `bytes`, lowering quality first and then size.
    static func fit(_ input: URL, under bytes: Int, to output: URL) throws {
        let source = try open(input)
        var side: Int?
        for _ in 0..<8 {
            try Task.checkCancellation()
            let image = try decode(source, maxPixelSize: side, name: input.lastPathComponent)
            var low = 0.35, high = 0.95
            var best: Double?
            for _ in 0..<6 {
                let middle = (low + high) / 2
                try write(image, to: output, format: .jpeg, quality: middle)
                if OutputFile.size(of: output) <= bytes { best = middle; low = middle } else { high = middle }
            }
            if let best {
                try write(image, to: output, format: .jpeg, quality: best)
                return
            }
            side = Int(Double(max(image.width, image.height)) * 0.75)
            if side! < 64 { break }
        }
        throw ConversionError.tooBigForTarget
    }

    // MARK: - Pixels

    /// An 8-bit canvas, keeping wide-colour photos (Display P3) in their own colour space.
    static func bitmap(width: Int, height: Int, like image: CGImage? = nil,
                       opaque: Bool = false) throws -> CGContext {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let space = image?.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? sRGB
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        func make(_ space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)
        }
        guard width > 0, height > 0, let context = make(space) ?? make(sRGB) else {
            throw ConversionError.cannotWrite
        }
        return context
    }

    static func flattened(_ image: CGImage) throws -> CGImage {
        let opaque: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
        if opaque.contains(image.alphaInfo), image.colorSpace?.model == .rgb,
           image.bitsPerComponent == 8 {
            return image
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let canvas = try bitmap(width: image.width, height: image.height, like: image, opaque: true)
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(bounds)
        canvas.draw(image, in: bounds)
        guard let result = canvas.makeImage() else { throw ConversionError.cannotWrite }
        return result
    }
}
