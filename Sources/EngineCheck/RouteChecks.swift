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
    // Choosing what goes on the wheel.
    for kind in FileKind.allCases {
        let all = Engine.allTypes(for: kind)
        let standard = Engine.standardWheelTypes(for: kind)
        check(all.count >= 2 && standard == Array(all.prefix(Engine.wheelLimit)),
              "\(kind.label): \(all.count) types to choose from, the first \(standard.count) on the wheel")
    }
    // The usual types come in the usual order, with none pushed to the end.
    let usual: [(FileKind, [String])] = [
        (.image, ["JPEG", "PNG", "HEIC", "WebP", "TIFF", "GIF", "PDF", "AVIF"]),
        (.video, ["MP4", "MOV", "GIF", "MP3", "M4A", "WAV", "MKV", "WebM"]),
        (.audio, ["MP3", "M4A", "WAV", "FLAC", "AAC", "AIFF", "OGG", "OPUS"]),
        (.text, ["PDF", "DOCX", "TXT", "RTF", "HTML", "EPUB", "MD", "ODT"]),
        (.spreadsheet, ["XLSX", "CSV", "PDF", "HTML", "JSON", "TSV", "MD", "DOCX"]),
    ]
    for (kind, expected) in usual {
        let standard = Engine.standardWheelTypes(for: kind)
        check(standard == expected, "\(kind.label): the usual wheel is \(standard.joined(separator: " "))")
    }
    let photo = try Engine.batch(for: [inputs.first { $0.pathExtension == "png" }!])
    let picked = Engine.wheelChoices(for: photo, picks: ["TXT", "GIF", "PNG", "JPEG"]).map(\.title)
    check(picked == ["JPEG", "GIF", "TXT"], "wheel picks keep the usual order and skip the file's own type (\(picked))")
    check(Engine.wheelChoices(for: photo, picks: []).count == Engine.wheelLimit, "no picks: the usual eight")
    let tooMany = Engine.allTypes(for: .image)
    check(Engine.wheelChoices(for: photo, picks: tooMany).count == Engine.wheelLimit, "never more than eight")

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
    let expected = title == "JPEG" ? "jpg" : title == "ALAC" ? "m4a" : title.lowercased()
    guard file.pathExtension.lowercased() == expected else { return "made .\(file.pathExtension)" }
    guard OutputFile.size(of: file) > 0 else { return "empty file" }
    let images = ["jpg", "png", "heic", "tiff", "gif", "webp", "avif", "bmp", "ico", "jp2", "icns", "tga"]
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
        if expected == "icns", image.width != image.height { return "icon not square" }
        return ""
    }
    if expected == "pdf" { return PDFDocument(url: file)?.pageCount ?? 0 > 0 ? "" : "unreadable PDF" }
    let media = ["mp4", "mov", "mkv", "webm", "avi", "m4a", "mp3", "wav", "flac", "aiff", "opus", "aac", "ogg",
                 "caf", "wma"]
    if media.contains(expected) {
        guard probeSeconds(file) > 0.5 else { return "no playable length" }
        if title == "ALAC", !probeCodec(file).contains("alac") { return "not Apple Lossless" }
        return ""
    }
    // Office files and e-books are zips inside: Pandoc must be able to read them back.
    if ["docx", "odt", "epub", "xlsx"].contains(expected) {
        return readBack(file, as: expected).isEmpty ? "Pandoc can't read it back" : ""
    }
    if expected == "pptx" {
        return zipListing(file).contains("ppt/slides/slide1.xml") ? "" : "no slides inside"
    }
    if expected == "json" {
        guard let data = try? Data(contentsOf: file), (try? JSONSerialization.jsonObject(with: data)) != nil
        else { return "not valid JSON" }
        return ""
    }
    if expected == "rtf" {
        return (try? NSAttributedString(url: file, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                        documentAttributes: nil))?.length ?? 0 > 0 ? "" : "unreadable RTF"
    }
    // Text of some kind: it must hold words.
    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    return text.contains(where: \.isLetter) ? "" : "no words inside"
}

/// Pandoc's plain-text reading of an Office file or e-book.
func readBack(_ url: URL, as format: String) -> String {
    let output = shellOutput("/opt/homebrew/bin/pandoc", ["-f", format, "-t", "plain", url.path])
    return output.trimmingCharacters(in: .whitespacesAndNewlines)
}

func zipListing(_ url: URL) -> String { shellOutput("/usr/bin/unzip", ["-l", url.path]) }

func probeCodec(_ url: URL) -> String {
    shellOutput("/opt/homebrew/bin/ffprobe", ["-v", "error", "-select_streams", "a:0", "-show_entries",
                                              "stream=codec_name", "-of", "csv=p=0", url.path])
}

func shellOutput(_ tool: String, _ arguments: [String]) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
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
        // Words in every picture, so "read the words" has something to read.
        let picture = textPicture([("Hello", small ? 64 : 110), ("World 42", small ? 44 : 80)],
                                  width: small ? 256 : 640, height: small ? 256 : 480)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, picture, nil)
        precondition(CGImageDestinationFinalize(destination), "couldn't make \(ext) sample")
        files.append(url)
    }
    let webp = at("picture.webp")
    shell("/opt/homebrew/bin/cwebp", ["-quiet", at("picture.png").path, "-o", webp.path])
    files.append(webp)
    let svg = at("drawing.svg")
    try """
    <svg xmlns="http://www.w3.org/2000/svg" width="120" height="80" viewBox="0 0 120 80">
      <rect width="120" height="80" fill="white"/><circle cx="100" cy="15" r="10" fill="#0a84ff"/>
      <text x="8" y="50" font-family="Helvetica" font-size="30" fill="black">Hello</text>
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
    let pptx = at("slides.pptx")
    try "# First slide\n\nHello there.\n\n# Second slide\n\n- one\n- two\n"
        .write(to: at("slides.md"), atomically: true, encoding: .utf8)
    shell("/opt/homebrew/bin/pandoc", [at("slides.md").path, "-o", pptx.path])
    precondition(FileManager.default.fileExists(atPath: pptx.path), "couldn't make pptx sample")
    files.append(pptx)

    // Spreadsheets. The Excel file is put together by hand, the way Excel stores words.
    let csv = at("prices.csv")
    try "Item,Price,Note\nApple,1.5,\"Red, crisp\"\nBread,2,\"Says \"\"fresh\"\"\"\nZip code,02134,\n"
        .write(to: csv, atomically: true, encoding: .utf8)
    let tsv = at("prices.tsv")
    try "Item\tPrice\nApple\t1.5\nBread\t2\n".write(to: tsv, atomically: true, encoding: .utf8)
    let xlsx = at("prices.xlsx")
    try makeExcel(xlsx, folder: folder.appendingPathComponent("excel parts"))
    files += [csv, tsv, xlsx]

    let html = at("page.html")
    try "<html><head><title>Page</title></head><body><h1>Hello</h1><p>Some words.</p></body></html>"
        .write(to: html, atomically: true, encoding: .utf8)
    files += [epub, html]
    return files
}

/// A small Excel file laid out the way Excel itself saves one: words in a shared list.
func makeExcel(_ url: URL, folder: URL) throws {
    func put(_ path: String, _ text: String) throws {
        let file = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
    try put("[Content_Types].xml", """
    <?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
    <Default Extension="xml" ContentType="application/xml"/>\
    <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
    <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>\
    <Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>\
    </Types>
    """)
    try put("_rels/.rels", """
    <?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
    </Relationships>
    """)
    try put("xl/workbook.xml", """
    <?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
    <sheets><sheet name="Prices" sheetId="1" r:id="rId7"/></sheets></workbook>
    """)
    try put("xl/_rels/workbook.xml.rels", """
    <?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId7" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>\
    <Relationship Id="rId8" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>\
    </Relationships>
    """)
    try put("xl/sharedStrings.xml", """
    <?xml version="1.0" encoding="UTF-8"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="4" uniqueCount="4">\
    <si><t>Item</t></si><si><t>Price</t></si><si><t>Apple</t></si><si><r><t>Brown </t></r><r><t>bread</t></r></si></sst>
    """)
    try put("xl/worksheets/sheet1.xml", """
    <?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>\
    <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>\
    <row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>1.5</v></c></row>\
    <row r="4"><c r="A4" t="s"><v>3</v></c><c r="C4"><v>2</v></c></row>\
    </sheetData></worksheet>
    """)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    process.arguments = ["-q", "-X", "-r", url.path, "."]
    process.currentDirectoryURL = folder
    try process.run()
    process.waitUntilExit()
    precondition(process.terminationStatus == 0, "couldn't make xlsx sample")
}
