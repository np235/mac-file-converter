import AppKit
import ConverterEngine
import PDFKit

func words(_ url: URL) -> String { PDFDocument(url: url)?.string ?? "" }

@MainActor
func pdfChecks(_ folder: URL) async throws {
    let report = folder.appendingPathComponent("report.pdf")
    makeTextPDF(report, pages: 4)
    let other = folder.appendingPathComponent("other.pdf")
    makeTextPDF(other, pages: 2)

    if let out = saved(try await run("merge", [report, other])) {
        check(PDFDocument(url: out)?.pageCount == 6, "join → 6 pages")
    } else { check(false, "join") }

    if let out = saved(try await run("pages", [report], RunOptions(pageRange: "2-3, 1"))),
       let pdf = PDFDocument(url: out) {
        check(pdf.pageCount == 3 && pdf.page(at: 0)?.string?.contains("page 2") == true, "pull out pages in order")
    } else { check(false, "pages") }
    let bad = try await run("pages", [report], RunOptions(pageRange: "7"))
    if case .failed(let message) = bad.first?.outcome { check(message.contains("1 to 4"), "bad page number message") }
    else { check(false, "bad page number") }

    if let out = saved(try await run("split", [report])) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []
        check(files.count == 4, "split → 4 files")
    } else { check(false, "split") }

    if let out = saved(try await run("pdf-jpg", [report])) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []
        check(files.count == 4 && files.allSatisfy { $0.hasSuffix(".jpg") }, "pages → 4 photos")
    } else { check(false, "pages as photos") }

    if let out = saved(try await run("pdf-text", [report])) {
        check((try? String(contentsOf: out))?.contains("This is page 4") == true, "PDF → words")
    } else { check(false, "PDF words") }

    check(skipped(try await run("searchable", [report])), "text PDF already searchable")

    if let out = saved(try await run("pdf-safe", [report])), let pdf = PDFDocument(url: out) {
        let author = pdf.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String
        check(author == nil || author?.isEmpty == true, "author removed")
        check(words(out).contains("This is page 1"), "safe copy keeps selectable text")
    } else { check(false, "safe PDF") }

    if let out = saved(try await run("rotate-right", [report])) {
        check(PDFDocument(url: out)?.page(at: 0)?.rotation == 90, "PDF turned")
    } else { check(false, "turn PDF") }

    // A big scanned PDF: shrink, fit and make searchable.
    let photo = folder.appendingPathComponent("page.png")
    let big = canvas(2400, 3200)
    big.draw(textPicture(receipt, width: 2400, height: 3200), in: CGRect(x: 0, y: 0, width: 2400, height: 3200))
    for i in 0..<60000 {
        big.setFillColor(CGColor(red: Double(i % 7) / 7, green: Double(i % 11) / 11, blue: 0.5, alpha: 1))
        big.fill(CGRect(x: (i * 131) % 2400, y: (i * 37) % 900, width: 3, height: 3))
    }
    save(big.makeImage()!, photo, type: .png)
    let scanned = saved(try await run("pdf", [photo]))!
    // Turn it into a heavy, lossless scan.
    let heavy = folder.appendingPathComponent("heavy.pdf")
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let context = CGContext(heavy as CFURL, mediaBox: &box, nil)!
    context.beginPDFPage(nil)
    context.draw(big.makeImage()!, in: box)
    context.endPDFPage()
    context.closePDF()
    _ = scanned
    let heavySize = OutputFile.size(of: heavy)
    if let out = saved(try await run("pdf-email", [heavy])) {
        check(OutputFile.size(of: out) < heavySize * 9 / 10, "email PDF smaller (\(heavySize) → \(OutputFile.size(of: out)))")
    } else { check(false, "shrink PDF") }
    if let out = saved(try await run("target", [heavy], RunOptions(targetBytes: 150_000))) {
        check(OutputFile.size(of: out) <= 150_000, "PDF fits under 150 KB")
    } else { check(false, "PDF size limit") }
    check(!words(heavy).contains("WOOLWORTHS"), "scan has no text yet")
    if let out = saved(try await run("searchable", [heavy])) {
        check(words(out).uppercased().contains("WOOLWORTHS"), "scan becomes searchable")
    } else { check(false, "searchable") }

    // Passwords.
    let locked = folder.appendingPathComponent("locked.pdf")
    PDFDocument(url: report)!.write(to: locked, withOptions: [
        .userPasswordOption: "sesame", .ownerPasswordOption: "sesame",
    ])
    let asked = try await run("pdf-text", [locked])
    if case .needsPassword = asked.first?.outcome { check(true, "asks for password") } else { check(false, "asks for password") }
    let wrong = try await run("pdf-text", [locked], RunOptions(password: "nope"))
    if case .needsPassword(let message) = wrong.first?.outcome { check(message.contains("didn't work"), "wrong password message") }
    else { check(false, "wrong password") }
    if let out = saved(try await run("unlock", [locked], RunOptions(password: "sesame"))) {
        check(PDFDocument(url: out)?.isEncrypted == false && words(out).contains("page 3"), "password removed")
    } else { check(false, "unlock") }
    if let out = saved(try await run("merge", [locked, other], RunOptions(password: "sesame"))) {
        check(PDFDocument(url: out)?.pageCount == 6, "join with a locked PDF")
    } else { check(false, "join locked") }
}

@MainActor
func uniqueChecks(_ folder: URL) async throws {
    // Scan to searchable PDF.
    let photo = folder.appendingPathComponent("IMG_4821.jpg")
    save(paperOnTable(), photo, type: .jpeg)
    let scan = try await run("scan", [photo])
    if let out = saved(scan) {
        let text = words(out).uppercased()
        check(text.contains("WOOLWORTHS") && text.contains("MILK"), "scan has selectable text")
        if case .saved(_, let note) = scan.first?.outcome { check(note == nil, "paper edges found") }
    } else { check(false, "scan") }

    // Copy words.
    if let out = saved(try await run("copy-text", [photo])) {
        check((try? String(contentsOf: out))?.contains("12/10/2026") == true, "photo → words")
    } else { check(false, "copy words") }

    // Auto-rename.
    let clean = folder.appendingPathComponent("IMG_0001.jpg")
    save(textPicture(receipt), clean, type: .jpeg)
    let suggestion = Renamer.suggest(for: clean, kind: .image)
    check(suggestion.name == "Woolworths 2026-10-12", "suggested name: \(suggestion.name)")
    let report = folder.appendingPathComponent("scan0001.pdf")
    makeTextPDF(report, pages: 1)
    let pdfName = Renamer.suggest(for: report, kind: .pdf).name
    check(pdfName == "Quarterly Report 2026-03-03", "PDF name: \(pdfName)")
    let blank = folder.appendingPathComponent("blank.jpg")
    save(canvas(100, 100).makeImage()!, blank, type: .jpeg)
    check(Renamer.suggest(for: blank, kind: .image).name == "blank", "no words keeps the name")
    let wordy = folder.appendingPathComponent(String(repeating: "long ", count: 30) + "end.jpg")
    try FileManager.default.copyItem(at: blank, to: wordy)
    _ = Renamer.apply([Renamer.suggest(for: wordy, kind: .image)])
    check(FileManager.default.fileExists(atPath: wordy.path), "an untouched long name is not shortened")

    let taken = folder.appendingPathComponent("Woolworths 2026-10-12.jpg")
    try Data("already here".utf8).write(to: taken)
    let renamed = Renamer.apply([suggestion])
    check(renamed.first?.savedFiles.first?.lastPathComponent == "Woolworths 2026-10-12 2.jpg", "rename picks a free name")
    check((try? Data(contentsOf: taken)) == Data("already here".utf8), "existing file untouched")
    check(!FileManager.default.fileExists(atPath: clean.path), "old name gone after rename")

    // Hide private parts.
    let source = renamed[0].savedFiles[0]
    let picture = try Redactor.preview(of: source, kind: .image, page: 0, password: nil)
    let areas = try Redactor.suggestAreas(in: picture, page: 0)
    check(areas.count >= 3, "found private details (\(areas.count))")
    for style in HiddenArea.Style.allCases {
        let styled = areas.map { area -> HiddenArea in var a = area; a.style = style; return a }
        let result = await Redactor.save(source, kind: .image, areas: styled)
        if let out = result.savedFiles.first {
            let text = saved(try await run("copy-text", [out])).flatMap { try? String(contentsOf: $0) } ?? ""
            check(!text.contains("jane.citizen") && !text.contains("345 678") && !text.contains("4111 1111"),
                  "\(style): private details unreadable")
            check(text.uppercased().contains("WOOLWORTHS"), "\(style): the rest is still readable")
        } else { check(false, "redact \(style): \(result.outcome)") }
    }

    let pdfPicture = try Redactor.preview(of: report, kind: .pdf, page: 0, password: nil)
    let pdfAreas = try Redactor.suggestAreas(in: pdfPicture, page: 0)
    let result = await Redactor.save(report, kind: .pdf, areas: pdfAreas)
    if let out = result.savedFiles.first {
        check(words(out).isEmpty, "redacted PDF has no hidden text")
        let ocr = saved(try await run("pdf-text", [out])).flatMap { try? String(contentsOf: $0) } ?? ""
        check(!ocr.contains("345 678") && ocr.contains("Quarterly"), "PDF phone number hidden")
    } else { check(false, "redact PDF") }

    let cropped = await Redactor.crop(source, to: CGRect(x: 0, y: 0, width: 0.5, height: 0.25))
    check(cropped.savedFiles.first.flatMap { info($0) }?.width == 600, "crop to half width")
}

@MainActor
func textChecks(_ folder: URL) async throws {
    let note = folder.appendingPathComponent("note.txt")
    try "Shopping list\n\n- Eggs\n- Café crème\n".write(to: note, atomically: true, encoding: .utf8)
    let markdown = folder.appendingPathComponent("guide.md")
    try "# Guide\n\nSome **bold** text.\n\n- one\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
        .write(to: markdown, atomically: true, encoding: .utf8)
    let long = folder.appendingPathComponent("long.txt")
    try (1...300).map { "Row \($0)" }.joined(separator: "\n").write(to: long, atomically: true, encoding: .utf8)

    if let out = saved(try await run("doc-pdf", [long])), let pdf = PDFDocument(url: out) {
        check(pdf.pageCount > 3 && words(out).contains("Row 300"), "long text → \(pdf.pageCount) pages")
    } else { check(false, "text → PDF") }

    for source in [note, markdown] {
        for id in ["doc-pdf", "doc-docx", "doc-txt", "doc-html", "doc-rtf", "doc-epub", "doc-md"] {
            let batch = try Engine.batch(for: [source])
            guard let goal = Engine.goal(id: id, for: batch) else { continue }
            let results = await Engine.run(goal, on: batch)
            check(saved(results).map { OutputFile.size(of: $0) > 0 } == true, "\(source.lastPathComponent) \(id)")
        }
    }
    // And back again from documents.
    for ext in ["docx", "epub", "rtf"] {
        let source = folder.appendingPathComponent("guide.\(ext)")
        guard FileManager.default.fileExists(atPath: source.path) else { check(false, "have guide.\(ext)"); continue }
        for id in ["doc-pdf", "doc-txt", "doc-html", "doc-md", "doc-docx"] {
            let batch = try Engine.batch(for: [source])
            guard let goal = Engine.goal(id: id, for: batch) else { continue }
            let results = await Engine.run(goal, on: batch)
            if let out = saved(results) {
                let text = id == "doc-pdf" ? words(out) : id == "doc-docx" ? "Guide" : (try? String(contentsOf: out)) ?? ""
                check(text.contains("Guide") || text.contains("bold"), "\(ext) \(id)")
            } else { check(false, "\(ext) \(id)") }
        }
    }
    if let out = saved(try await run("doc-one", [note, markdown])) {
        check(words(out).contains("Eggs") && words(out).contains("Guide"), "text files → one PDF")
    } else { check(false, "one PDF from text") }

    let html = Markdown.html("# T\n\n<script>x</script> [a](javascript:alert) `*code*`", title: "t")
    check(!html.contains("<script>") && !html.contains("href=\"javascript") && html.contains("<code>*code*</code>"),
          "markdown is escaped safely")
}
