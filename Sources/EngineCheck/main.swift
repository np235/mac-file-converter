import AppKit
import ConverterEngine
import ImageIO
import PDFKit
import UniformTypeIdentifiers

// Engine self-test. Run with: swift run EngineCheck
// Pass a web address to also test a live page: swift run EngineCheck example.com

var failures = 0

func check(_ condition: Bool, _ label: String) {
    Swift.print("\(condition ? "PASS" : "FAIL")  \(label)")
    if !condition { failures += 1 }
}

/// A noisy picture (so file sizes behave like a photo) with a see-through corner.
func makeImage(_ url: URL, type: UTType, width: Int, height: Int,
               frames: Int = 1, orientation: Int = 1) {
    let destination = CGImageDestinationCreateWithURL(
        url as CFURL, type.identifier as CFString, frames, nil)!
    for frame in 0..<frames {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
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

struct Info { let type: String; let width: Int; let height: Int; let frames: Int }

func info(_ url: URL) -> Info? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let type = CGImageSourceGetType(source) as String?,
          let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    else { return nil }
    return Info(type: type, width: p[kCGImagePropertyPixelWidth] as? Int ?? 0,
                height: p[kCGImagePropertyPixelHeight] as? Int ?? 0,
                frames: CGImageSourceGetCount(source))
}

func saved(_ results: [FileResult]) -> URL? {
    if case .saved(let url) = results.first?.outcome { return url }
    Swift.print("      outcome: \(String(describing: results.first?.outcome))")
    return nil
}

func custom(_ format: OutputFormat, maxPixelSize: Int? = nil) -> Goal {
    Goal(id: "custom", action: .convert, title: "", detail: "", symbol: "",
         settings: ConversionSettings(format: format, maxPixelSize: maxPixelSize))
}

@MainActor
func runChecks() async throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EngineCheck-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let keep = CommandLine.arguments.contains("--keep")
    defer { if !keep { try? FileManager.default.removeItem(at: folder) } }

    // Every input format to every output format.
    let inputs: [(UTType, String)] = [(.jpeg, "jpg"), (.png, "png"), (.heic, "heic"),
                                      (.tiff, "tiff"), (.gif, "gif")]
    for (type, ext) in inputs {
        let url = folder.appendingPathComponent("from-\(ext).\(ext)")
        makeImage(url, type: type, width: 400, height: 300)
        let original = try Data(contentsOf: url)
        let batch = try Engine.batch(for: [url])
        for format in OutputFormat.allCases {
            let results = await Engine.run(custom(format), on: batch)
            if format.type == type {
                if case .skipped = results[0].outcome { check(true, "\(ext) → \(format) skipped") }
                else { check(false, "\(ext) → \(format) should be skipped") }
            } else if let out = saved(results) {
                let ok = format == .pdf
                    ? PDFDocument(url: out)?.pageCount == 1
                    : info(out)?.type == format.type.identifier && info(out)?.width == 400
                check(ok, "\(ext) → \(format)")
            } else {
                check(false, "\(ext) → \(format)")
            }
        }
        check(try Data(contentsOf: url) == original, "\(ext) original untouched")
    }

    // Never overwrite.
    let photo = folder.appendingPathComponent("photo.png")
    makeImage(photo, type: .png, width: 3000, height: 2000)
    let batch = try Engine.batch(for: [photo])
    let goals = Engine.goals(for: batch)
    check(!goals.contains { $0.id == "png" }, "PNG button hidden for a PNG")
    let jpeg = goals.first { $0.id == "jpeg" }!
    let first = saved(await Engine.run(jpeg, on: batch))
    let second = saved(await Engine.run(jpeg, on: batch))
    check(first?.lastPathComponent == "photo.jpg", "first copy is photo.jpg")
    check(second?.lastPathComponent == "photo 2.jpg", "second copy is photo 2.jpg")

    // Shrink.
    let email = goals.first { $0.id == "email" }!
    if let out = saved(await Engine.run(email, on: batch)) {
        check(info(out)?.width == 2048 && info(out)?.height == 1365, "email size is 2048 wide")
        check(out.lastPathComponent == "photo (email).jpg", "email file name")
        check(OutputFile.size(of: out) < OutputFile.size(of: photo), "email copy is smaller")
    } else { check(false, "email shrink") }

    let tiny = folder.appendingPathComponent("tiny.jpg")
    let flat = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let tinyOut = CGImageDestinationCreateWithURL(
        tiny as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(tinyOut, flat.makeImage()!,
        [kCGImageDestinationLossyCompressionQuality: 0.1] as CFDictionary)
    precondition(CGImageDestinationFinalize(tinyOut))
    let tinyResult = await Engine.run(email, on: try Engine.batch(for: [tiny]))
    if case .skipped = tinyResult[0].outcome { check(true, "already-small file left alone") }
    else { check(false, "already-small file left alone: \(tinyResult[0].outcome)") }

    // Rotated phone photo comes out upright.
    let turned = folder.appendingPathComponent("turned.jpg")
    makeImage(turned, type: .jpeg, width: 400, height: 300, orientation: 6)
    if let out = saved(await Engine.run(custom(.png), on: try Engine.batch(for: [turned]))) {
        check(info(out)?.width == 300 && info(out)?.height == 400, "rotation applied")
    } else { check(false, "rotation") }

    // Animated GIF stays animated; multi-page TIFF keeps its pages in a PDF.
    let animation = folder.appendingPathComponent("moving.gif")
    makeImage(animation, type: .gif, width: 200, height: 100, frames: 3)
    if let out = saved(await Engine.run(custom(.gif, maxPixelSize: 100),
                                        on: try Engine.batch(for: [animation]))) {
        // A resize counts as a change even though the format is the same.
        check(info(out)?.frames == 3 && info(out)?.width == 100, "GIF resize keeps frames")
    } else { check(false, "GIF resize") }

    let scans = folder.appendingPathComponent("scans.tiff")
    makeImage(scans, type: .tiff, width: 100, height: 200, frames: 3)
    if let out = saved(await Engine.run(custom(.pdf), on: try Engine.batch(for: [scans]))) {
        check(PDFDocument(url: out)?.pageCount == 3, "3-page TIFF → 3-page PDF")
    } else { check(false, "TIFF pages") }

    // A damaged file fails politely without stopping the rest.
    let broken = folder.appendingPathComponent("broken.jpg")
    try Data("not a picture".utf8).write(to: broken)
    let mixed = await Engine.run(custom(.png), on: try Engine.batch(for: [broken, turned]))
    if case .failed(let message) = mixed[0].outcome { check(message.contains("damaged"), "damaged file message") }
    else { check(false, "damaged file message") }
    if case .saved = mixed[1].outcome { check(true, "next file still converted") }
    else { check(false, "next file still converted") }

    // Detection and friendly errors.
    func rejects(_ urls: [URL], _ expected: ConversionError, _ label: String) {
        do { _ = try Engine.batch(for: urls); check(false, label) }
        catch { check(error as? ConversionError == expected, label) }
    }
    rejects([folder], .folder, "folders rejected")
    let page = folder.appendingPathComponent("letter.html")
    let paragraphs = (1...150).map { "<p>Line \($0): the quick brown fox jumps over the lazy dog.</p>" }
    try Data("<html><head><title>Letter</title></head><body>\(paragraphs.joined())</body></html>".utf8)
        .write(to: page)
    rejects([page, turned], .mixedKinds, "mixed drop rejected")
    check((try? Engine.webAddress(from: "example.com"))?.absoluteString == "https://example.com",
          "bare address gets https")
    check((try? Engine.webAddress(from: "hello")) == nil, "nonsense address rejected")
    check((try? Engine.webAddress(from: "file:///etc/hosts")) == nil, "file address rejected")

    // HTML → paged A4 PDF.
    let web = Engine.goals(for: try Engine.batch(for: [page]))[0]
    if let out = saved(await Engine.run(web, on: try Engine.batch(for: [page]))),
       let pdf = PDFDocument(url: out) {
        let box = pdf.page(at: 0)!.bounds(for: .mediaBox)
        check(pdf.pageCount > 1, "long page split into \(pdf.pageCount) pages")
        check(abs(box.width - 595.28) < 2 && abs(box.height - 841.89) < 2,
              "A4 pages (\(Int(box.width)) × \(Int(box.height)))")
        let text = pdf.string ?? ""
        check(text.contains("Line 1:") && text.contains("Line 150:"), "text is selectable and complete")
    } else { check(false, "HTML → PDF") }

    // Cancelling stops early.
    let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
    let cancelledImages = Task { @MainActor in
        await Engine.run(custom(.tiff), on: try! Engine.batch(for: [turned, photo]))
    }
    cancelledImages.cancel()
    let none = await cancelledImages.value
    check(none.isEmpty, "cancel before start does nothing")

    // This address never answers, so only cancelling can end it quickly.
    let started = Date()
    let slow = Task { @MainActor in
        await Engine.run(web, on: try! Engine.batch(for: [URL(string: "http://10.255.255.1")!]),
                         webOutputFolder: folder)
    }
    try await Task.sleep(nanoseconds: 1_500_000_000)
    slow.cancel()
    let stopped = await slow.value
    check(stopped.isEmpty && Date().timeIntervalSince(started) < 10, "cancel stops a slow web page")
    check(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == before,
          "cancelling leaves no files behind")

    // Optional live web page.
    if let address = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") }) {
        let url = try Engine.webAddress(from: address)
        let results = await Engine.run(web, on: try Engine.batch(for: [url]), webOutputFolder: folder)
        if let out = saved(results) {
            let pdf = PDFDocument(url: out)
            check((pdf?.pageCount ?? 0) > 0, "live page → \(out.lastPathComponent)")
        } else { check(false, "live page") }
    }

    if keep { Swift.print("Files kept in \(folder.path)") }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    do { try await runChecks() }
    catch { check(false, "unexpected error: \(error)") }
    Swift.print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) failed.")
    exit(failures == 0 ? 0 : 1)
}
app.run()
