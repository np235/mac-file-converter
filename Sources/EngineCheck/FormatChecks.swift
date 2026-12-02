import ImageIO
import ConverterEngine
import UniformTypeIdentifiers

/// Every file type the wheel offers really produces that file type.
@MainActor
func formatChecks(_ folder: URL) async throws {
    let photo = folder.appendingPathComponent("photo.png")
    // Words in it, so "read the words" has something to read.
    let words = CGImageDestinationCreateWithURL(photo as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(words, textPicture([("Hello", 110), ("World 42", 80)], width: 800, height: 600), nil)
    precondition(CGImageDestinationFinalize(words), "couldn't make the photo")
    let pdf = folder.appendingPathComponent("paper.pdf")
    makeTextPDF(pdf, pages: 1)
    let long = folder.appendingPathComponent("long.pdf")
    makeTextPDF(long, pages: 3)
    let clip = folder.appendingPathComponent("clip.mov")
    try await makeVideo(clip, seconds: 2, width: 640, height: 480)
    let tone = folder.appendingPathComponent("tone.wav")
    try makeTone(tone, seconds: 2)
    let note = folder.appendingPathComponent("note.md")
    try "# Title\n\nSome words.\n".write(to: note, atomically: true, encoding: .utf8)
    let page = folder.appendingPathComponent("page.html")
    try "<h1>Hello</h1><p>Some words.</p>".write(to: page, atomically: true, encoding: .utf8)

    for input in [photo, pdf, clip, tone, note, page] {
        let batch = try Engine.batch(for: [input])
        let choices = Engine.formatChoices(for: batch)
        check((2...20).contains(choices.count),
              "\(input.lastPathComponent) offers \(choices.map(\.title).joined(separator: " "))")
        check(!choices.contains { $0.title.lowercased() == input.pathExtension },
              "\(input.lastPathComponent) doesn't offer its own type")
        for choice in choices {
            let results = await Engine.run(choice, on: batch, options: RunOptions(
                outputFolder: folder.appendingPathComponent("\(input.pathExtension)-\(choice.title)")))
            let made = results.first?.savedFiles.first?.pathExtension.uppercased() ?? ""
            // Apple Lossless is saved in an .m4a file.
            let expected = ["JPEG": "JPG", "ALAC": "M4A"][choice.title] ?? choice.title
            check(made == expected.uppercased(),
                  "\(input.pathExtension) → \(choice.title) (\(results.first.map { "\($0.outcome)" } ?? "nothing"))")
        }
    }

    // The suggested type depends on what is dragged.
    let suggestions: [(FileKind, [String], String)] = [
        (.image, ["a.heic"], "JPEG"), (.image, ["a.png"], "JPEG"), (.image, ["a.jpg", "b.jpeg"], "PDF"),
        (.image, ["a.jpg", "b.png"], "JPEG"), (.pdf, ["a.pdf"], "JPEG"), (.video, ["a.mov"], "MP4"),
        (.video, ["a.mkv"], "MP4"), (.video, ["a.mp4"], ExternalTool.ffmpeg.isInstalled ? "MP3" : "M4A"),
        (.audio, ["a.wav"], ExternalTool.ffmpeg.isInstalled ? "MP3" : "M4A"), (.audio, ["a.mp3"], "M4A"),
        (.text, ["a.md"], "PDF"), (.document, ["a.docx"], "PDF"), (.webPage, ["a.html"], "PDF"),
    ]
    for (kind, names, expected) in suggestions {
        let sample = Batch(kind: kind, urls: names.map { folder.appendingPathComponent($0) })
        let found = Engine.suggestedFormat(for: sample)?.title
        check(found == expected, "\(names.joined(separator: " + ")) suggests \(expected) (\(found ?? "nothing"))")
    }

    // Several pages become a folder of pictures.
    let batch = try Engine.batch(for: [long])
    let out = saved(await Engine.run(Engine.formatChoices(for: batch)[0], on: batch))
    check(out?.lastPathComponent == "long" && (try? FileManager.default.contentsOfDirectory(atPath: out!.path))?.count == 3,
          "3 page PDF → folder of 3 pictures")
    // A mixed pile still offers types that some of the files need.
    let jpeg = folder.appendingPathComponent("a.jpg")
    makeImage(jpeg, type: .jpeg, width: 100, height: 100)
    let two = try Engine.batch(for: [jpeg, photo])
    check(Engine.formatChoices(for: two).map(\.title).contains("JPEG"), "mixed photo types still offer JPEG")
}
