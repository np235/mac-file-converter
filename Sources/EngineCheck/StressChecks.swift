import AppKit
import ConverterEngine
import PDFKit
import UniformTypeIdentifiers

/// Pushes every kind of job hard: many files, big files, odd names, repeats, several jobs
/// at once, damaged files of the newer types, files that vanish, and moving lots of files.
/// Run alone with: swift run EngineCheck --only=stress
@MainActor
func stressChecks(_ folder: URL) async throws {
    let files = FileManager.default
    func at(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// Runs the "Convert to" choice with this title on these files.
    func convert(_ urls: [URL], to title: String, into out: URL? = nil) async throws -> [FileResult] {
        let batch = try Engine.batch(for: urls)
        guard let goal = Engine.formatChoices(for: batch).first(where: { $0.title == title }) else {
            check(false, "\(urls.first?.lastPathComponent ?? "?") offers \(title)")
            return []
        }
        return await Engine.run(goal, on: batch, options: RunOptions(outputFolder: out))
    }
    func made(_ results: [FileResult]) -> [URL] { results.flatMap(\.savedFiles) }
    func readable(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) ?? 0 > 0
    }

    // MARK: Many files at once

    let many = at("many")
    try files.createDirectory(at: many, withIntermediateDirectories: true)
    var pictures: [URL] = []
    for index in 0..<150 {
        let url = many.appendingPathComponent("photo \(index).png")
        makeImage(url, type: .png, width: 120, height: 90)
        pictures.append(url)
    }
    let start = Date()
    let batchOut = at("many-out")
    let jpegs = made(try await convert(pictures, to: "JPEG", into: batchOut))
    let jpegNames = Set(jpegs.map(\.lastPathComponent))
    check(jpegs.count == 150 && jpegNames.count == 150, "150 pictures → 150 JPEGs, all different names (\(jpegs.count))")
    check(jpegs.allSatisfy { info($0)?.type == UTType.jpeg.identifier }, "all 150 are real JPEGs")
    Swift.print("      150 pictures took \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    let pdfOfAll = made(try await convert(Array(pictures.prefix(60)), to: "PDF", into: at("many-pdf")))
    check(pdfOfAll.count == 60 && pdfOfAll.allSatisfy { PDFDocument(url: $0)?.pageCount == 1 }, "60 pictures → 60 PDFs")

    // MARK: The same job again and again

    let again = at("again.png")
    makeImage(again, type: .png, width: 300, height: 200)
    let original = try Data(contentsOf: again)
    var repeats: [URL] = []
    for _ in 0..<5 { repeats += made(try await convert([again], to: "JPEG")) }
    check(Set(repeats.map(\.path)).count == 5 && repeats.allSatisfy { files.fileExists(atPath: $0.path) },
          "the same job 5 times makes 5 files, none replaced (\(repeats.map(\.lastPathComponent)))")
    check(try Data(contentsOf: again) == original, "the original is untouched after 5 runs")

    // MARK: Several different jobs at the same time

    let photo = at("together.png")
    makeImage(photo, type: .png, width: 640, height: 480)
    let paper = at("together.pdf")
    makeTextPDF(paper, pages: 3)
    let tone = at("together.wav")
    try makeTone(tone, seconds: 3)
    let table = at("together.csv")
    try "name,amount\nTea,3.50\nCake,4.20\n".write(to: table, atomically: true, encoding: .utf8)
    let note = at("together.md")
    try "# Together\n\nSome words.\n".write(to: note, atomically: true, encoding: .utf8)
    let clip = at("together.mov")
    try await makeVideo(clip, seconds: 2, width: 320, height: 240)
    let jobs: [(URL, String)] = [(photo, "WebP"), (paper, "DOCX"), (tone, "MP3"), (table, "XLSX"),
                                 (note, "PDF"), (clip, "MP4"), (photo, "HEIC"), (paper, "TXT")]
    let together = Date()
    let outcomes = await withTaskGroup(of: (String, Bool).self) { group in
        for (url, title) in jobs {
            group.addTask { @MainActor in
                let results = (try? await convert([url], to: title)) ?? []
                return ("\(url.pathExtension) → \(title)", made(results).first.map(readable) ?? false)
            }
        }
        var all: [(String, Bool)] = []
        for await outcome in group { all.append(outcome) }
        return all
    }
    for (label, ok) in outcomes.sorted(by: { $0.0 < $1.0 }) { check(ok, "at the same time: \(label)") }
    Swift.print("      8 jobs at once took \(String(format: "%.1f", Date().timeIntervalSince(together))) s")

    // MARK: Big files

    let huge = at("huge.png")
    makeImage(huge, type: .png, width: 8000, height: 6000)
    for title in ["JPEG", "HEIC", "PDF", "WebP"] {
        let out = made(try await convert([huge], to: title))
        check(out.count == 1 && readable(out[0]), "8000 × 6000 picture → \(title)")
    }
    let shrunk = try await run("email", [huge])
    check(shrunk.first?.savedFiles.first.map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) ?? 0 }
          .map { $0 > 0 && $0 < 30_000_000 } ?? false, "8000 × 6000 picture made smaller")

    let thick = at("thick.pdf")
    makeTextPDF(thick, pages: 200)
    let thickText = made(try await convert([thick], to: "TXT"))
    check(thickText.first.flatMap { try? String(contentsOf: $0) }?.contains("This is page 200") ?? false, "200 page PDF → TXT")
    let thickWord = made(try await convert([thick], to: "DOCX"))
    check(thickWord.count == 1 && readable(thickWord[0]), "200 page PDF → DOCX")
    let thickPictures = made(try await convert([thick], to: "JPEG"))
    let pages = thickPictures.first.flatMap { try? files.contentsOfDirectory(atPath: $0.path) }?.count ?? 0
    check(pages == 200, "200 page PDF → 200 pictures (\(pages))")

    // A big spreadsheet with awkward cells survives a round trip.
    var rows = ["id,name,note,amount,code"]
    for index in 0..<50_000 {
        rows.append("\(index),\"Smith, Jo \(index)\",\"says \"\"hi\"\"\nnext line\",\(Double(index) / 4),00\(index % 97)")
    }
    let bigTable = at("big.csv")
    try (rows.joined(separator: "\n") + "\n").write(to: bigTable, atomically: true, encoding: .utf8)
    let tableStart = Date()
    let excel = made(try await convert([bigTable], to: "XLSX"))
    check(excel.count == 1 && readable(excel[0]), "50,000 row CSV → XLSX")
    Swift.print("      50,000 rows took \(String(format: "%.1f", Date().timeIntervalSince(tableStart))) s")
    if let excel = excel.first {
        let back = made(try await convert([excel], to: "CSV", into: at("big-back")))
        let text = back.first.flatMap { try? String(contentsOf: $0) } ?? ""
        check(text.contains("\"Smith, Jo 49999\"") && text.contains("\"says \"\"hi\"\"\nnext line\"")
              && text.contains("0042"), "XLSX → CSV keeps commas, quotes, line breaks and leading zeros")
        let json = made(try await convert([excel], to: "JSON"))
        let parsed = json.first.flatMap { try? JSONSerialization.jsonObject(with: Data(contentsOf: $0)) as? [[String: Any]] }
        check(parsed?.count == 50_000, "XLSX → JSON has all 50,000 rows (\(parsed?.count ?? 0))")
    }

    let long = at("long.mov")
    try await makeVideo(long, seconds: 60, width: 640, height: 360)
    for title in ["MP4", "GIF", "MP3", "JPEG"] {
        let out = made(try await convert([long], to: title))
        check(out.count == 1 && readable(out[0]), "60 second video → \(title)")
    }

    // MARK: Odd spreadsheets

    let oddTables: [(String, String)] = [
        ("header only", "a,b,c\n"), ("one column", "word\nalpha\nbeta\n"),
        ("ragged", "a,b,c\n1\n1,2,3,4,5\n\n"), ("semicolons", "a;b\n1,5;2,5\n"),
        ("unicode", "名前,emoji\n東京,🎉\nZoë,café\n"), ("no line end", "a,b\n1,2"),
    ]
    for (label, text) in oddTables {
        let url = at("\(label).csv")
        try text.write(to: url, atomically: true, encoding: .utf8)
        for title in ["XLSX", "JSON", "PDF"] {
            let out = made(try await convert([url], to: title))
            check(out.count == 1 && readable(out[0]), "\(label) CSV → \(title)")
        }
    }

    // MARK: Odd names through every outside tool

    let oddName = "Zoë’s 🎉 file — (copy) $HOME & 'quotes'"
    let oddJobs: [(String, String, (URL) async throws -> Void)] = [
        ("csv", "XLSX", { try "a,b\n1,2\n".write(to: $0, atomically: true, encoding: .utf8) }),
        ("wav", "OGG", { try makeTone($0, seconds: 1) }),
        ("md", "EPUB", { try "# Hi\n\nWords.\n".write(to: $0, atomically: true, encoding: .utf8) }),
        ("mov", "WebP", { try await makeVideo($0, seconds: 1, width: 160, height: 120) }),
        ("pdf", "PPTX", { makeTextPDF($0, pages: 1) }),
        ("png", "WebP", { makeImage($0, type: .png, width: 100, height: 100) }),
        ("mov", "AVI", { try await makeVideo($0, seconds: 1, width: 160, height: 120) }),
    ]
    for (ext, title, make) in oddJobs {
        let url = at("\(oddName).\(ext)")
        try? files.removeItem(at: url)
        try await make(url)
        let out = made(try await convert([url], to: title))
        check(out.count == 1 && readable(out[0]) && out[0].lastPathComponent.hasPrefix("Zoë’s 🎉"),
              "odd name: \(ext) → \(title)")
    }

    // MARK: Damaged files of the newer types

    for ext in ["xlsx", "csv", "tsv", "pptx", "avi", "ogg", "flac", "jp2", "icns", "tga", "avif", "webm", "svg"] {
        for (label, data) in [("empty", Data()), ("junk", Data((0..<4000).map { UInt8($0 * 13 % 251) }))] {
            let damaged = at("damaged")
            try files.createDirectory(at: damaged, withIntermediateDirectories: true)
            let url = damaged.appendingPathComponent("\(label).\(ext)")
            try data.write(to: url)
            guard let batch = try? Engine.batch(for: [url]),
                  let goal = Engine.formatChoices(for: batch).first else {
                check(true, "\(label).\(ext) is turned away at the door")
                continue
            }
            let before = try files.contentsOfDirectory(atPath: damaged.path).count
            let results = await Engine.run(goal, on: batch)
            let after = try files.contentsOfDirectory(atPath: damaged.path).count
            switch results.first?.outcome {
            case .failed(let message):
                let polite = !message.contains("Error Domain") && !message.contains("NS") && message.count < 200
                check(polite && before == after, "\(label).\(ext) → \(goal.title) explained, nothing left behind")
                if !polite { Swift.print("      message: \(message)") }
            case .saved(let urls, _):
                // A few junk files are still valid text (CSV, TSV, SVG): fine if the result is real.
                check(["csv", "tsv"].contains(ext) && urls.allSatisfy(readable), "\(label).\(ext) → \(goal.title)")
            default:
                check(false, "\(label).\(ext) → \(goal.title): \(String(describing: results.first?.outcome))")
            }
        }
    }

    // MARK: A file that vanishes before its turn

    let vanish = (0..<3).map { at("vanish \($0).png") }
    for url in vanish { makeImage(url, type: .png, width: 80, height: 80) }
    let vanishBatch = try Engine.batch(for: vanish)
    try files.removeItem(at: vanish[1])
    let vanishGoal = Engine.formatChoices(for: vanishBatch).first { $0.title == "JPEG" }!
    let vanished = await Engine.run(vanishGoal, on: vanishBatch)
    let savedCount = vanished.filter { !$0.savedFiles.isEmpty }.count
    var vanishPolite = false
    if case .failed(let message) = vanished.first(where: { $0.input == vanish[1] })?.outcome {
        vanishPolite = !message.contains("Error Domain") && message.count < 200
    }
    check(savedCount == 2 && vanishPolite, "a file deleted mid-batch is explained; the others still convert")

    // MARK: Moving lots of files, with clashes

    let source = at("move-from")
    let target = at("move-to")
    try files.createDirectory(at: source, withIntermediateDirectories: true)
    try files.createDirectory(at: target, withIntermediateDirectories: true)
    var toMove: [URL] = []
    for index in 0..<100 {
        let name = "item \(index).txt"
        let url = source.appendingPathComponent(name)
        try "mine \(index)".write(to: url, atomically: true, encoding: .utf8)
        toMove.append(url)
        // Half of them clash with a file already there.
        if index % 2 == 0 {
            try "theirs \(index)".write(to: target.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }
    let moves = FileActions.move(toMove, to: target)
    let movedCount = moves.filter { !$0.savedFiles.isEmpty }.count
    let inTarget = try files.contentsOfDirectory(atPath: target.path).count
    let theirsKept = (0..<100).filter { $0 % 2 == 0 }.allSatisfy {
        (try? String(contentsOf: target.appendingPathComponent("item \($0).txt"))) == "theirs \($0)"
    }
    check(movedCount == 100 && inTarget == 150 && theirsKept, "100 files moved, 50 clashes kept apart, nothing replaced")
    check((try files.contentsOfDirectory(atPath: source.path)).isEmpty, "the moved files left their old folder")
    let paths = FileActions.pathText([at("\(oddName).csv"), at("two\nlines.png")])
    check(paths.components(separatedBy: "\n").first == at("\(oddName).csv").path, "Copy Path keeps odd names whole")
}
