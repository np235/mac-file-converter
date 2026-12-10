import ConverterEngine
import ImageIO
import PDFKit
import UniformTypeIdentifiers

struct Info { let type: String; let width: Int; let height: Int; let frames: Int; let properties: [CFString: Any] }

func info(_ url: URL) -> Info? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let type = CGImageSourceGetType(source) as String?,
          let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    else { return nil }
    return Info(type: type, width: p[kCGImagePropertyPixelWidth] as? Int ?? 0,
                height: p[kCGImagePropertyPixelHeight] as? Int ?? 0,
                frames: CGImageSourceGetCount(source), properties: p)
}

func saved(_ results: [FileResult]) -> URL? {
    if case .saved(let urls, _) = results.first?.outcome { return urls.first }
    Swift.print("      outcome: \(String(describing: results.first?.outcome))")
    return nil
}

func skipped(_ results: [FileResult]) -> Bool {
    if case .skipped = results.first?.outcome { return true }
    Swift.print("      outcome: \(String(describing: results.first?.outcome))")
    return false
}

func custom(_ format: OutputFormat, maxPixelSize: Int? = nil) -> Goal {
    Goal(id: "custom", action: .convert, title: "", operation: .image(
        ConversionSettings(format: format, maxPixelSize: maxPixelSize)))
}

/// Windows icons are 256 pixels and square. Mac icons are square at a standard size up to
/// 512. Other pictures keep their 400 pixel width.
func rightSize(_ info: Info?, _ format: OutputFormat) -> Bool {
    guard let info else { return false }
    switch format {
    case .ico: return info.width == 256 && info.height == 256
    case .icns: return info.width == info.height && [16, 32, 64, 128, 256, 512].contains(info.width)
    default: return info.width == 400
    }
}

/// Runs one named button on some files.
@MainActor
func run(_ id: String, _ urls: [URL], _ options: RunOptions = RunOptions()) async throws -> [FileResult] {
    let batch = try Engine.batch(for: urls)
    guard let goal = Engine.goal(id: id, for: batch) else {
        check(false, "no button '\(id)' for \(urls.map(\.lastPathComponent))")
        return []
    }
    return await Engine.run(goal, on: batch, options: options)
}

/// A web server on this Mac that takes the call and never answers. An unreachable
/// address won't do: a VPN or proxy may reply for it straight away.
struct SilentServer {
    private let socketNumber: Int32
    let url: URL

    init() throws {
        let number = socket(AF_INET, SOCK_STREAM, 0)
        socketNumber = number
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ready = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(number, $0, length) == 0 && listen(number, 8) == 0
                    && getsockname(number, $0, &length) == 0
            }
        }
        guard ready else { throw POSIXError(.EADDRNOTAVAIL) }
        url = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))")!
    }

    func stop() { close(socketNumber) }
}

@MainActor
func imageChecks(_ folder: URL) async throws {
    // Every input format to every output format.
    let inputs: [(UTType, String)] = [(.jpeg, "jpg"), (.png, "png"), (.heic, "heic"),
                                      (.tiff, "tiff"), (.gif, "gif")]
    for (type, ext) in inputs {
        let url = folder.appendingPathComponent("from-\(ext).\(ext)")
        makeImage(url, type: type, width: 400, height: 300)
        let original = try Data(contentsOf: url)
        let batch = try Engine.batch(for: [url])
        for format in OutputFormat.available {
            let results = await Engine.run(custom(format), on: batch)
            if format.type == type {
                check(skipped(results), "\(ext) → \(format) skipped")
            } else if let out = saved(results) {
                let ok = format == .pdf
                    ? PDFDocument(url: out)?.pageCount == 1
                    : info(out)?.type == format.type.identifier && rightSize(info(out), format)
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
    check(Engine.goal(id: "png", for: batch) != nil, "PNG button exists")
    let first = saved(try await run("jpeg", [photo]))
    let second = saved(try await run("jpeg", [photo]))
    check(first?.lastPathComponent == "photo.jpg", "first copy is photo.jpg")
    check(second?.lastPathComponent == "photo 2.jpg", "second copy is photo 2.jpg")

    if let out = saved(try await run("email", [photo])) {
        check(info(out)?.width == 2048 && info(out)?.height == 1365, "email size is 2048 wide")
        check(out.lastPathComponent == "photo (email).jpg", "email file name")
        check(OutputFile.size(of: out) < OutputFile.size(of: photo), "email copy is smaller")
    } else { check(false, "email shrink") }

    let tiny = folder.appendingPathComponent("tiny.jpg")
    let flat = canvas(8, 8)
    save(flat.makeImage()!, tiny, type: .jpeg, properties: [kCGImageDestinationLossyCompressionQuality: 0.1])
    check(skipped(try await run("email", [tiny])), "already-small file left alone")

    // Rotated phone photo comes out upright.
    let turned = folder.appendingPathComponent("turned.jpg")
    makeImage(turned, type: .jpeg, width: 400, height: 300, orientation: 6)
    if let out = saved(try await run("png", [turned])) {
        check(info(out)?.width == 300 && info(out)?.height == 400, "rotation applied")
    } else { check(false, "rotation") }

    let animation = folder.appendingPathComponent("moving.gif")
    makeImage(animation, type: .gif, width: 200, height: 100, frames: 3)
    if let out = saved(await Engine.run(custom(.gif, maxPixelSize: 100),
                                        on: try Engine.batch(for: [animation]))) {
        check(info(out)?.frames == 3 && info(out)?.width == 100, "GIF resize keeps frames")
    } else { check(false, "GIF resize") }

    let scans = folder.appendingPathComponent("scans.tiff")
    makeImage(scans, type: .tiff, width: 100, height: 200, frames: 3)
    if let out = saved(try await run("pdf", [scans])) {
        check(PDFDocument(url: out)?.pageCount == 3, "3-page TIFF → 3-page PDF")
    } else { check(false, "TIFF pages") }

    // Combine, rotate, crop, size limit.
    if let out = saved(try await run("one-pdf", [photo, turned])) {
        check(PDFDocument(url: out)?.pageCount == 2, "two photos → one PDF")
    } else { check(false, "one PDF") }
    if let out = saved(try await run("rotate-right", [photo])) {
        check(info(out)?.width == 2000 && info(out)?.height == 3000, "turn right swaps sides")
    } else { check(false, "turn") }
    if let out = saved(try await run("square", [photo])) {
        check(info(out)?.width == info(out)?.height, "square crop")
    } else { check(false, "square") }
    if let out = saved(try await run("target", [photo], RunOptions(targetBytes: 400_000))) {
        check(OutputFile.size(of: out) <= 400_000, "photo fits under 400 KB (\(OutputFile.size(of: out)))")
    } else { check(false, "target size") }

    // Location is removed.
    let located = folder.appendingPathComponent("located.jpg")
    save(textPicture([("Hi", 40)], width: 300, height: 300), located, type: .jpeg, properties: [
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 33.8, kCGImagePropertyGPSLatitudeRef: "S",
                                        kCGImagePropertyGPSLongitude: 151.2, kCGImagePropertyGPSLongitudeRef: "E"],
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "my house"],
    ])
    check(info(located)?.properties[kCGImagePropertyGPSDictionary] != nil, "fixture has location")
    if let out = saved(try await run("safe", [located])) {
        let p = info(out)?.properties
        check(p?[kCGImagePropertyGPSDictionary] == nil, "location removed")
        check((p?[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment] == nil,
              "comment removed")
    } else { check(false, "safe to share") }

    // A damaged file fails politely without stopping the rest.
    let broken = folder.appendingPathComponent("broken.jpg")
    try Data("not a picture".utf8).write(to: broken)
    let mixed = try await run("png", [broken, turned])
    if case .failed(let message) = mixed.first?.outcome { check(message.contains("damaged"), "damaged file message") }
    else { check(false, "damaged file message") }
    check(mixed.last?.savedFiles.count == 1, "next file still converted")

    // Folders and mixed drops.
    let nested = folder.appendingPathComponent("album/inner")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    makeImage(nested.appendingPathComponent("deep.png"), type: .png, width: 10, height: 10)
    try Data("x".utf8).write(to: nested.appendingPathComponent("ignored.xyz"))
    try Data("words".utf8).write(to: nested.appendingPathComponent("note.txt"))
    let found = try Engine.batches(for: [folder.appendingPathComponent("album")])
    check(Set(found.map(\.kind)) == [.image, .text], "folder grouped by kind")
    check(found.flatMap(\.urls).count == 2, "unknown files in folders ignored")
    func rejects(_ urls: [URL], _ expected: ConversionError, _ label: String) {
        do { _ = try Engine.batch(for: urls); check(false, label) }
        catch { check(error as? ConversionError == expected, label) }
    }
    rejects([nested.appendingPathComponent("ignored.xyz")], .unsupported("ignored.xyz"), "unknown file rejected")
    rejects([photo, nested.appendingPathComponent("note.txt")], .mixedKinds, "mixed drop rejected")
    check((try? Engine.webAddress(from: "example.com"))?.absoluteString == "https://example.com",
          "bare address gets https")
    check((try? Engine.webAddress(from: "hello")) == nil, "nonsense address rejected")
    check((try? Engine.webAddress(from: "file:///etc/hosts")) == nil, "file address rejected")
}

@MainActor
func webChecks(_ folder: URL) async throws {
    let page = folder.appendingPathComponent("letter.html")
    let paragraphs = (1...150).map { "<p>Line \($0): the quick brown fox jumps over the lazy dog.</p>" }
    try Data("<html><head><title>Letter</title></head><body>\(paragraphs.joined())</body></html>".utf8)
        .write(to: page)
    if let out = saved(try await run("web-pdf", [page])), let pdf = PDFDocument(url: out) {
        let box = pdf.page(at: 0)!.bounds(for: .mediaBox)
        check(pdf.pageCount > 1, "long page split into \(pdf.pageCount) pages")
        check(abs(box.width - 595.28) < 2 && abs(box.height - 841.89) < 2,
              "A4 pages (\(Int(box.width)) × \(Int(box.height)))")
        let text = pdf.string ?? ""
        check(text.contains("Line 1:") && text.contains("Line 150:"), "text is selectable and complete")
    } else { check(false, "HTML → PDF") }
    if let out = saved(try await run("web-text", [page])) {
        check((try? String(contentsOf: out))?.contains("Line 150") == true, "web page → words")
    } else { check(false, "web words") }

    // Cancelling stops early.
    let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
    let server = try SilentServer()
    defer { server.stop() }
    let batch = try Engine.batch(for: [server.url])
    let goal = Engine.goals(for: batch)[0]
    // This address never answers, so only cancelling can end it quickly.
    let started = Date()
    let slow = Task { @MainActor in
        await Engine.run(goal, on: batch, options: RunOptions(webOutputFolder: folder))
    }
    try await Task.sleep(nanoseconds: 1_500_000_000)
    slow.cancel()
    let stopped = await slow.value
    check(stopped.isEmpty && Date().timeIntervalSince(started) < 10, "cancel stops a slow web page")
    check(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == before,
          "cancelling leaves no files behind")
}
