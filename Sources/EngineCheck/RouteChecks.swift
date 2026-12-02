import AVFoundation
import ConverterEngine
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Every type-to-type route the app counts, run on a real file of each type.
@MainActor
func routeChecks(_ folder: URL) async throws {
    let samples = folder.appendingPathComponent("samples")
    try FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)
    let inputs = try await makeRouteSamples(samples)

    let counted = Engine.conversionRoutes()
    check(Set(counted).count == counted.count, "no route is counted twice")
    Swift.print("     \(counted.count) routes from \(Engine.inputTypeCount) types")
    for (from, list) in Dictionary(grouping: counted, by: \.from).sorted(by: { $0.key < $1.key }) {
        Swift.print("     \(from) → \(list.map(\.to).joined(separator: " "))")
    }

    var tried = Set<Engine.Route>()
    for input in inputs {
        let batch = try Engine.batch(for: [input])
        let from = input.pathExtension.uppercased()
        let choices = Engine.formatChoices(for: batch)
        check(Engine.wheelChoices(for: batch).count <= Engine.wheelLimit,
              "\(from): the wheel shows at most \(Engine.wheelLimit) types")
        if let suggested = Engine.suggestedFormat(for: batch) {
            check(Engine.wheelChoices(for: batch).contains(suggested), "\(from): suggested type is on the wheel")
        }
        for choice in choices {
            let route = Engine.Route(from: from, to: choice.title.uppercased())
            tried.insert(route)
            let out = folder.appendingPathComponent("\(from)-\(choice.title)")
            let results = await Engine.run(choice, on: batch, options: RunOptions(outputFolder: out))
            let made = results.first?.savedFiles.first
            let problem = made.flatMap { usable($0, as: choice.title) } ?? "\(results.first.map { "\($0.outcome)" } ?? "nothing")"
            check(made != nil && problem.isEmpty, "\(from) → \(choice.title)\(problem.isEmpty ? "" : " (\(problem))")")
        }
    }
    let untested = Set(counted.filter { $0.from != "WEB ADDRESS" }).subtracting(tried)
    check(untested.isEmpty, "every counted route was run (\(untested.map { "\($0.from)→\($0.to)" }.sorted()))")
}

/// "" if the new file is a real, readable file of the expected type, or what is wrong.
@MainActor
func usable(_ url: URL, as title: String) -> String? {
    var isFolder: ObjCBool = false
    FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
    // A PDF of several pages becomes a folder of pictures.
    let file = isFolder.boolValue
        ? (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil))?.first
        : url
    guard let file else { return "empty folder" }
    let expected = title == "JPEG" ? "jpg" : title.lowercased()
    guard file.pathExtension.lowercased() == expected else { return "made .\(file.pathExtension)" }
    guard OutputFile.size(of: file) > 0 else { return "empty file" }
    let images = ["jpg", "png", "heic", "tiff", "gif", "webp", "avif", "bmp", "ico"]
    if images.contains(expected) {
        if expected == "webp" {
            // Apple can read WebP even though it can't write it.
            guard CGImageSourceCreateWithURL(file as CFURL, nil).map(CGImageSourceGetCount) ?? 0 > 0 else {
                return "unreadable picture"
            }
            return ""
        }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width > 0 else {
            return "unreadable picture"
        }
        if expected == "ico", max(image.width, image.height) > 256 { return "icon too big" }
        return ""
    }
    if expected == "pdf" { return PDFDocument(url: file)?.pageCount ?? 0 > 0 ? "" : "unreadable PDF" }
    if ["mp4", "mov", "mkv", "webm", "m4a", "mp3", "wav", "flac", "aiff", "opus"].contains(expected) {
        return probeSeconds(file) > 0.5 ? "" : "no playable length"
    }
    return ""
}

/// The length FFmpeg reads, which works for every media type made here.
func probeSeconds(_ url: URL) -> Double {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffprobe")
    process.arguments = ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", url.path]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return 0 }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Double(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
}

/// One small real file of every type that can be opened.
@MainActor
func makeRouteSamples(_ folder: URL) async throws -> [URL] {
    func at(_ name: String) -> URL { folder.appendingPathComponent(name) }
    var files: [URL] = []
    let ffmpeg = "/opt/homebrew/bin/ffmpeg"

    // Pictures.
    let pictures: [(String, UTType)] = [
        ("jpg", .jpeg), ("png", .png), ("heic", .heic), ("tiff", .tiff), ("gif", .gif), ("bmp", .bmp),
        ("avif", UTType("public.avif")!), ("jp2", UTType("public.jpeg-2000")!), ("ico", .ico),
        ("icns", .icns), ("tga", UTType("com.truevision.tga-image")!),
    ]
    for (ext, type) in pictures {
        let url = at("picture.\(ext)")
        let small = ext == "ico" || ext == "icns"
        makeImage(url, type: type, width: small ? 256 : 640, height: small ? 256 : 480)
        files.append(url)
    }
    let webp = at("picture.webp")
    shell("/opt/homebrew/bin/cwebp", ["-quiet", at("picture.png").path, "-o", webp.path])
    files.append(webp)
    let svg = at("drawing.svg")
    try """
    <svg xmlns="http://www.w3.org/2000/svg" width="120" height="80" viewBox="0 0 120 80">
      <rect width="120" height="80" fill="#0a84ff"/><circle cx="60" cy="40" r="25" fill="white"/>
    </svg>
    """.write(to: svg, atomically: true, encoding: .utf8)
    files.append(svg)

    // PDF.
    let pdf = at("paper.pdf")
    makeTextPDF(pdf, pages: 1)
    files.append(pdf)

    // Video: Apple makes the MOV and MP4, FFmpeg the rest from the MP4.
    let mp4 = at("clip.mp4")
    try await makeVideo(mp4, seconds: 2, width: 320, height: 240)
    let mov = at("clip.mov")
    try await makeVideo(mov, seconds: 2, width: 320, height: 240)
    files += [mov, mp4]
    let m4v = at("clip.m4v")
    try FileManager.default.copyItem(at: mp4, to: m4v)
    files.append(m4v)
    let videoRecipes: [(String, [String])] = [
        ("mkv", ["-c", "copy"]), ("avi", ["-c:v", "mpeg4", "-c:a", "mp3"]),
        ("webm", ["-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8", "-c:a", "libopus"]),
        ("wmv", ["-c:v", "wmv2", "-c:a", "wmav2"]), ("flv", ["-c:v", "flv1", "-c:a", "mp3", "-ar", "44100"]),
        ("mpg", ["-c:v", "mpeg2video", "-c:a", "mp2"]), ("3gp", ["-c:v", "h264", "-c:a", "aac"]),
        ("mts", ["-c:v", "h264", "-c:a", "aac", "-f", "mpegts"]),
    ]
    for (ext, codec) in videoRecipes {
        let url = at("clip.\(ext)")
        shell(ffmpeg, ["-nostdin", "-y", "-i", mp4.path] + codec + [url.path])
        precondition(FileManager.default.fileExists(atPath: url.path), "couldn't make \(ext) sample")
        files.append(url)
    }

    // Sound: a WAV tone, and FFmpeg for the rest.
    let wav = at("tone.wav")
    try makeTone(wav, seconds: 2)
    files.append(wav)
    let soundRecipes: [(String, [String])] = [
        ("m4a", ["-c:a", "aac"]), ("mp3", ["-c:a", "libmp3lame"]), ("aac", ["-c:a", "aac"]),
        ("aiff", []), ("flac", []), ("caf", ["-c:a", "pcm_s16le"]),
        ("ogg", ["-c:a", "vorbis", "-strict", "-2", "-ac", "2"]), ("opus", ["-c:a", "libopus"]),
        ("wma", ["-c:a", "wmav2"]),
    ]
    for (ext, codec) in soundRecipes {
        let url = at("tone.\(ext)")
        shell(ffmpeg, ["-nostdin", "-y", "-i", wav.path] + codec + [url.path])
        precondition(FileManager.default.fileExists(atPath: url.path), "couldn't make \(ext) sample")
        files.append(url)
    }

    // Text and documents.
    let txt = at("note.txt")
    try "Shopping list\n\nMilk, bread and eggs.\n".write(to: txt, atomically: true, encoding: .utf8)
    let md = at("notes.md")
    try "# Notes\n\nSome **bold** words.\n\n- one\n- two\n".write(to: md, atomically: true, encoding: .utf8)
    files += [txt, md]
    for ext in ["rtf", "docx", "doc", "odt"] {
        let url = at("letter.\(ext)")
        shell("/usr/bin/textutil", ["-convert", ext, txt.path, "-output", url.path])
        precondition(FileManager.default.fileExists(atPath: url.path), "couldn't make \(ext) sample")
        files.append(url)
    }
    let epub = at("book.epub")
    shell("/opt/homebrew/bin/pandoc", [md.path, "-o", epub.path, "--metadata", "title=Book"])
    precondition(FileManager.default.fileExists(atPath: epub.path), "couldn't make epub sample")
    let html = at("page.html")
    try "<html><head><title>Page</title></head><body><h1>Hello</h1><p>Some words.</p></body></html>"
        .write(to: html, atomically: true, encoding: .utf8)
    files += [epub, html]
    return files
}
