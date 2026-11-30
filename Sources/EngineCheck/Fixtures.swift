import AppKit
import AVFoundation
import ConverterEngine
import ImageIO
import PDFKit
import UniformTypeIdentifiers

// Makes the sample files the checks use.

func save(_ image: CGImage, _ url: URL, type: UTType, properties: [CFString: Any] = [:]) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    precondition(CGImageDestinationFinalize(destination), "could not create \(url.lastPathComponent)")
}

func canvas(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

/// A noisy picture (so file sizes behave like a photo) with a see-through corner.
func makeImage(_ url: URL, type: UTType, width: Int, height: Int,
               frames: Int = 1, orientation: Int = 1) {
    let destination = CGImageDestinationCreateWithURL(
        url as CFURL, type.identifier as CFString, frames, nil)!
    for frame in 0..<frames {
        let context = canvas(width, height)
        let pixels = context.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var seed: UInt32 = 12345 &+ UInt32(frame)
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            pixels[offset] = UInt8(truncatingIfNeeded: seed >> 24)
            pixels[offset + 1] = UInt8(truncatingIfNeeded: seed >> 16)
            pixels[offset + 2] = UInt8(truncatingIfNeeded: frame * 80)
            pixels[offset + 3] = 255
        }
        context.clear(CGRect(x: 0, y: 0, width: width / 4, height: height / 4))
        CGImageDestinationAddImage(destination, context.makeImage()!,
                                   [kCGImagePropertyOrientation: orientation] as CFDictionary)
    }
    precondition(CGImageDestinationFinalize(destination), "could not create test image")
}

/// Black text on white. Each line is (text, point size).
func textPicture(_ lines: [(String, CGFloat)], width: Int = 1200, height: Int = 1600) -> CGImage {
    let context = canvas(width, height)
    context.setFillColor(.white)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    var y = CGFloat(height) - 120
    for (text, size) in lines {
        y -= size * 1.8
        (text as NSString).draw(at: CGPoint(x: 100, y: y), withAttributes: [
            .font: NSFont(name: "Helvetica", size: size)!, .foregroundColor: NSColor.black,
        ])
    }
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()!
}

let receipt: [(String, CGFloat)] = [
    ("WOOLWORTHS", 90), ("Tax Invoice", 44), ("Date: 12/10/2026", 44),
    ("Milk 2L        $3.10", 44), ("Bread          $4.00", 44),
    ("Email: jane.citizen@example.com", 44), ("Phone: 0412 345 678", 44),
    ("Card 4111 1111 1111 1111", 44),
]

/// The receipt lying at an angle on a dark table.
func paperOnTable() -> CGImage {
    let paper = textPicture(receipt)
    let context = canvas(2000, 2400)
    context.setFillColor(CGColor(red: 0.16, green: 0.11, blue: 0.08, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 2000, height: 2400))
    context.translateBy(x: 1000, y: 1200)
    context.rotate(by: 0.12)
    context.draw(paper, in: CGRect(x: -600, y: -800, width: 1200, height: 1600))
    return context.makeImage()!
}

/// A PDF with real (selectable) text, one heading per page.
func makeTextPDF(_ url: URL, pages: Int) {
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let context = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextAuthor: "Secret Author"] as CFDictionary)!
    for page in 1...pages {
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("Quarterly Report" as NSString).draw(at: CGPoint(x: 60, y: 740),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 30)])
        ("This is page \(page). Dated 3 March 2026. Call 0412 345 678." as NSString)
            .draw(at: CGPoint(x: 60, y: 660), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
    }
    context.closePDF()
}

/// A short video with a moving square, plus a tone.
func makeVideo(_ url: URL, seconds: Int, width: Int = 1280, height: Int = 720, sound: Bool = true) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: url.pathExtension == "mov" ? .mov : .mp4)
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
    ])
    video.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
    ])
    writer.add(video)
    let location = AVMutableMetadataItem()
    location.identifier = .quickTimeMetadataLocationISO6709
    location.value = "-33.8688+151.2093/" as NSString
    location.dataType = kCMMetadataBaseDataType_UTF8 as String
    writer.metadata = [location]

    let soundFile = url.deletingPathExtension().appendingPathExtension("tone.wav")
    if sound { try makeTone(soundFile, seconds: seconds) }
    let silent = sound ? url.deletingPathExtension().appendingPathExtension("silent.\(url.pathExtension)") : url
    _ = silent

    precondition(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<(seconds * 30) {
        while !video.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        let row = CVPixelBufferGetBytesPerRow(buffer!)
        let base = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
        var seed = UInt32(frame &* 7919 &+ 1)
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let inside = abs(x - frame * 8) < 60 && abs(y - height / 2) < 60
                let noise = UInt8(truncatingIfNeeded: seed >> 27)
                let p = y * row + x * 4
                base[p] = inside ? 255 : 120 &+ noise
                base[p + 1] = inside ? 255 : 60 &+ noise
                base[p + 2] = inside ? 255 : noise
                base[p + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    video.markAsFinished()
    await writer.finishWriting()
    precondition(writer.status == .completed, "video fixture failed")

    guard sound else { return }
    // Adds the tone to the picture.
    let composition = AVMutableComposition()
    for (source, type) in [(url, AVMediaType.video), (soundFile, AVMediaType.audio)] {
        let asset = AVURLAsset(url: source)
        let track = try await asset.loadTracks(withMediaType: type)[0]
        let copy = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try copy.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: CMTimeValue(seconds), timescale: 1)),
                                 of: track, at: .zero)
    }
    let joined = url.deletingLastPathComponent().appendingPathComponent("joined-\(UUID().uuidString).\(url.pathExtension)")
    let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
    session.outputURL = joined
    session.outputFileType = url.pathExtension == "mov" ? .mov : .mp4
    session.metadata = [location]
    await session.export()
    precondition(session.status == .completed, "fixture export failed: \(String(describing: session.error))")
    try FileManager.default.removeItem(at: url)
    try FileManager.default.removeItem(at: soundFile)
    try FileManager.default.moveItem(at: joined, to: url)
}

/// A plain 16-bit stereo WAV tone.
func makeTone(_ url: URL, seconds: Int) throws {
    let rate = 44_100, count = rate * seconds
    var data = Data()
    func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + count * 4))
    data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(2))
    put(UInt32(rate)); put(UInt32(rate * 4)); put(UInt16(4)); put(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); put(UInt32(count * 4))
    for i in 0..<count {
        let sample = Int16(8000 * sin(Double(i) * 2 * .pi * 440 / Double(rate)))
        put(sample); put(sample)
    }
    try data.write(to: url)
}

func shell(_ path: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try? process.run()
    process.waitUntilExit()
}
