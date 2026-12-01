import AppKit
import AVFoundation
import ConverterEngine
import PDFKit
import UniformTypeIdentifiers

/// The text read from a PDF's pictures, ignoring any stored text.
@MainActor
private func seen(_ url: URL) async throws -> String {
    let picture = try Redactor.preview(of: url, kind: .pdf, page: 0, password: nil)
    let file = url.deletingLastPathComponent().appendingPathComponent("seen-\(UUID().uuidString).png")
    save(picture, file, type: .png)
    let result = try await run("copy-text", [file])
    return result.first?.savedFiles.first.flatMap { try? String(contentsOf: $0) } ?? ""
}

@MainActor
func edgeChecks(_ folder: URL) async throws {
    let files = FileManager.default

    // Awkward names.
    for name in ["-dash first.png", "Émoji 🎉 & spaces (1).PNG", String(repeating: "n", count: 245) + ".png",
                 String(repeating: "é", count: 120) + ".png", "two..dots.v1.2.png", "a:b.png"] {
        let url = folder.appendingPathComponent(name)
        // Image I/O can't create the longest names itself, so make it short, then rename.
        let plain = folder.appendingPathComponent("plain.png")
        makeImage(plain, type: .png, width: 2600, height: 100)
        try files.moveItem(at: plain, to: url)
        let results = try await run("email", [url])
        check(results.first?.savedFiles.count == 1, "awkward name: \(name.prefix(30))")
    }

    // Empty and damaged files of every kind explain themselves.
    for ext in ["jpg", "png", "heic", "pdf", "mp4", "mkv", "mp3", "wav", "docx", "doc", "odt", "epub", "rtf"] {
        for (label, data) in [("empty", Data()), ("junk", Data((0..<4000).map { UInt8($0 * 7 % 251) }))] {
            let url = folder.appendingPathComponent("\(label).\(ext)")
            try data.write(to: url)
            let batch = try Engine.batch(for: [url])
            guard let goal = Engine.goals(for: batch).first(where: { $0.interaction == .none && $0.action != .combine }) else { continue }
            let before = try files.contentsOfDirectory(atPath: folder.path).count
            let results = await Engine.run(goal, on: batch)
            let after = try files.contentsOfDirectory(atPath: folder.path).count
            var polite = false
            if case .failed(let message) = results.first?.outcome {
                polite = !message.contains("Error Domain") && !message.contains("NS") && message.count < 200
                if !polite { Swift.print("      message: \(message)") }
            }
            // A few odd inputs are readable as text; that is fine as long as nothing crashes.
            let ok = polite || (ext == "rtf" || ext == "doc")
            check(ok && (polite ? before == after : true), "\(label).\(ext) → \(goal.id) explained")
            if !ok { Swift.print("      outcome: \(String(describing: results.first?.outcome))") }
        }
    }

    // Read-only folder.
    let locked = folder.appendingPathComponent("locked-folder")
    try files.createDirectory(at: locked, withIntermediateDirectories: true)
    let inside = locked.appendingPathComponent("photo.png")
    makeImage(inside, type: .png, width: 100, height: 100)
    try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    let denied = try await run("jpeg", [inside])
    if case .failed(let message) = denied.first?.outcome { check(message.contains("not allowed"), "read-only folder explained") }
    else { check(false, "read-only folder") }
    let cannot = Renamer.apply([NameSuggestion(url: inside, name: "new")])
    if case .failed = cannot.first?.outcome { check(files.fileExists(atPath: inside.path), "read-only rename leaves the file") }
    else { check(false, "read-only rename") }
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)

    // Unusual pixel formats.
    for (name, space, info, bits) in [
        ("gray", CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, CGImageAlphaInfo.none.rawValue, 8),
        ("deep", CGColorSpace(name: CGColorSpace.sRGB)!, CGImageAlphaInfo.premultipliedLast.rawValue, 16),
        ("cmyk", CGColorSpace(name: CGColorSpace.genericCMYK)!, CGImageAlphaInfo.none.rawValue, 8),
    ] {
        let context = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: bits, bytesPerRow: 0,
                                space: space, bitmapInfo: info)!
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 150, height: 200))
        let url = folder.appendingPathComponent("\(name).\(name == "cmyk" ? "jpg" : "png")")
        save(context.makeImage()!, url, type: name == "cmyk" ? .jpeg : .png)
        for id in ["pdf", "safe", "rotate-right", "square", "email", "archive"] {
            let results = try await run(id, [url])
            var ok = results.first?.savedFiles.count == 1
            if case .skipped = results.first?.outcome { ok = true }
            check(ok, "\(name) image: \(id)")
            if !ok { Swift.print("      outcome: \(String(describing: results.first?.outcome))") }
        }
    }

    // PDF pages that are turned, or have an offset visible area.
    let plain = folder.appendingPathComponent("plain.pdf")
    makeTextPDF(plain, pages: 1)
    for degrees in [90, 180, 270] {
        let document = PDFDocument(url: plain)!
        document.page(at: 0)!.rotation = degrees
        let turned = folder.appendingPathComponent("turned\(degrees).pdf")
        document.write(to: turned)
        // Turn the picture back upright and make sure all of it is there.
        let picture = try Redactor.preview(of: turned, kind: .pdf, page: 0, password: nil)
        let sideways = degrees != 180
        check((picture.width > picture.height) == sideways, "rotated \(degrees) preview shape")
        let image = folder.appendingPathComponent("turned\(degrees).png")
        save(picture, image, type: .png)
        var upright = image
        for _ in 0..<((360 - degrees) / 90) {
            upright = try await run("rotate-right", [upright])[0].savedFiles[0]
        }
        let text = try await run("copy-text", [upright]).first?.savedFiles.first.flatMap { try? String(contentsOf: $0) } ?? ""
        check(text.contains("Quarterly") && text.contains("345 678"), "rotated \(degrees) page drawn completely")
        let safe = try await run("pdf-safe", [turned])[0].savedFiles[0]
        let size = PDFDocument(url: safe)!.page(at: 0)!.bounds(for: .mediaBox).size
        check((size.width > size.height) == sideways && words(safe).contains("Quarterly"), "rotated \(degrees) safe copy")
        let small = await Redactor.save(turned, kind: .pdf, areas: [])
        check(small.savedFiles.count == 1, "rotated \(degrees) redact")
    }
    let cropped = PDFDocument(url: plain)!
    cropped.page(at: 0)!.setBounds(CGRect(x: 40, y: 620, width: 460, height: 170), for: .cropBox)
    let window = folder.appendingPathComponent("window.pdf")
    cropped.write(to: window)
    let shown = try await seen(window)
    check(shown.contains("Quarterly") && shown.contains("345 678"), "offset page area drawn in place: \(shown.prefix(60))")
    let safeWindow = try await run("pdf-safe", [window])[0].savedFiles[0]
    check(try await seen(safeWindow).contains("345 678"), "offset page area survives a safe copy")

    // Flattened pages keep their words where they were.
    let bigger = folder.appendingPathComponent("bigger.pdf")
    makeTextPDF(bigger, pages: 30)
    let flat = try await run("target", [bigger], RunOptions(targetBytes: OutputFile.size(of: bigger) - 1))
    if let out = flat.first?.savedFiles.first {
        let page = PDFDocument(url: out)!.page(at: 0)!
        let hit = PDFDocument(url: out)!.findString("Quarterly", withOptions: [])
        let y = hit.first.map { $0.bounds(for: $0.pages[0]).midY } ?? 0
        check(abs(y - 752) < 30, "hidden text lines up (y \(Int(y)) of \(Int(page.bounds(for: .mediaBox).height)))")
    } else {
        // Pictures of text pages can be bigger than the text itself.
        if case .failed = flat.first?.outcome { check(true, "impossible size explained") }
        else { check(false, "flatten: \(String(describing: flat.first?.outcome))") }
    }

    // Portrait video, as phones record it.
    let clip = folder.appendingPathComponent("wide.mov")
    try await makeVideo(clip, seconds: 2)
    let tall = try await run("rotate-right", [clip])[0].savedFiles[0]
    if let out = try await run("video-smaller", [tall]).first?.savedFiles.first {
        let m = await media(out)
        check(m.video == CGSize(width: 720, height: 1280), "portrait stays portrait: \(String(describing: m.video))")
    } else { check(false, "portrait smaller") }
    if let out = try await run("join", [tall, clip]).first?.savedFiles.first {
        let m = await media(out)
        check(m.video == CGSize(width: 720, height: 1280) && abs(m.seconds - 4) < 0.3, "portrait join: \(String(describing: m.video))")
    } else { check(false, "portrait join") }
    if let out = try await run("gif", [tall]).first?.savedFiles.first {
        check(info(out)!.height > info(out)!.width, "portrait GIF")
    } else { check(false, "portrait GIF") }

    // A name that collides with a folder or the original.
    let doc = folder.appendingPathComponent("same.txt")
    try "hello".write(to: doc, atomically: true, encoding: .utf8)
    try files.createDirectory(at: folder.appendingPathComponent("same.pdf"), withIntermediateDirectories: true)
    let results = try await run("doc-pdf", [doc])
    check(results.first?.savedFiles.first?.lastPathComponent == "same 2.pdf", "folder with the same name is left alone")
}
