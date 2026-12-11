import AppKit
import ConverterEngine
import Foundation

/// The file actions wheel's engine parts: path text, Terminal folder, Move, Cut,
/// Copy, Paste and their Undo.
@MainActor
func actionChecks(_ folder: URL) async throws {
    let files = FileManager.default
    func make(_ path: String, _ text: String = "x") -> URL {
        let url = folder.appendingPathComponent(path)
        try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
    func folderAt(_ path: String) -> URL {
        let url = folder.appendingPathComponent(path, isDirectory: true)
        try? files.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // Copy Path
    let a = make("one/a b.txt"), b = make("two/ü.mp3")
    let web = URL(string: "https://example.com/page")!
    check(FileActions.pathText([a, b, web]) == "\(a.path)\n\(b.path)\nhttps://example.com/page",
          "Copy Path: one full path per line, in order")
    check(FileActions.pathText([]) == "", "Copy Path: nothing gives no text")

    // Terminal
    let one = folderAt("one")
    check(FileActions.terminalFolder(for: [a])?.path == one.standardizedFileURL.path, "Terminal: a file opens its folder")
    check(FileActions.terminalFolder(for: [one])?.path == one.standardizedFileURL.path, "Terminal: a folder opens itself")
    check(FileActions.terminalFolder(for: [a, b])?.path == folder.standardizedFileURL.path,
          "Terminal: files in two folders open the folder they share")
    let app = folderAt("Thing.app/Contents")
    check(FileActions.terminalFolder(for: [app.deletingLastPathComponent()])?.path == folder.standardizedFileURL.path,
          "Terminal: an app opens where it sits")
    check(FileActions.terminalFolder(for: [web]) == nil, "Terminal: a web address has no folder")

    // Move, with clashes
    let history = History(file: nil)
    let target = folderAt("target")
    let clash = make("target/report.pdf", "already here")
    let report = make("from/report.pdf", "moving")
    let photo = make("from/photo.jpg")
    let dotted = folderAt("from/v1.2 files")
    _ = make("from/v1.2 files/inside.txt")
    let results = FileActions.move([report, photo, dotted], to: target)
    let places = results.flatMap(\.savedFiles).map(\.lastPathComponent)
    check(places == ["report 2.pdf", "photo.jpg", "v1.2 files"], "Move: clash gets a number, folder keeps its name (\(places))")
    check((try? String(contentsOf: clash, encoding: .utf8)) == "already here", "Move: the file already there is untouched")
    check(!files.fileExists(atPath: report.path) && !files.fileExists(atPath: dotted.path), "Move: originals have gone")
    check(files.fileExists(atPath: target.appendingPathComponent("v1.2 files/inside.txt").path), "Move: folder contents came too")

    let entry = history.record("Move to target", results: results, isRename: true)
    check(entry?.renames.count == 3, "Move: recorded for Undo")
    check(history.undo(entry!) == nil, "Move: Undo reports no problem")
    check(files.fileExists(atPath: report.path) && files.fileExists(atPath: photo.path)
          && files.fileExists(atPath: dotted.appendingPathComponent("inside.txt").path),
          "Move: Undo puts everything back")
    check((try? String(contentsOf: report, encoding: .utf8)) == "moving" && files.fileExists(atPath: clash.path),
          "Move: Undo kept the right files apart")

    // Undo when something new is in the old place: nothing is replaced.
    let again = FileActions.move([photo], to: target)
    let newcomer = make("from/photo.jpg", "new one")
    let second = history.record("Move", results: again, isRename: true)!
    check(history.undo(second) != nil, "Move: Undo explains when the old place is taken")
    check((try? String(contentsOf: newcomer, encoding: .utf8)) == "new one"
          && files.fileExists(atPath: target.appendingPathComponent("photo.jpg").path),
          "Move: Undo never replaces the new file")

    // Things that can't be moved.
    let inside = FileActions.move([dotted], to: dotted)
    check(inside.first.map { if case .failed = $0.outcome { return true } else { return false } } == true,
          "Move: a folder can't go into itself")
    let deeper = folderAt("from/v1.2 files/deeper")
    check(FileActions.move([dotted], to: deeper).first.map { if case .failed = $0.outcome { return true } else { return false } } == true,
          "Move: a folder can't go into its own subfolder")
    check(FileActions.move([report], to: report.deletingLastPathComponent()).first.map {
        if case .skipped = $0.outcome { return true } else { return false } } == true,
          "Move: already in that folder is skipped")
    let gone = folder.appendingPathComponent("from/gone.txt")
    check(FileActions.move([gone], to: target).first.map { if case .failed = $0.outcome { return true } else { return false } } == true,
          "Move: a missing file fails politely")
    check(FileActions.move([newcomer], to: folder.appendingPathComponent("nowhere")).first.map {
        if case .failed = $0.outcome { return true } else { return false } } == true,
          "Move: a missing folder fails politely")
    check(files.fileExists(atPath: newcomer.path), "Move: a failed move leaves the file where it was")

    try clipboardChecks(folder.appendingPathComponent("clipboard", isDirectory: true))

    // Many clashes in a row.
    let crowd = folderAt("crowd")
    for _ in 0..<12 {
        let item = make("loose/same.txt", UUID().uuidString)
        _ = FileActions.move([item], to: crowd)
    }
    let names = Set((try? files.contentsOfDirectory(atPath: crowd.path)) ?? [])
    check(names.count == 12 && names.contains("same.txt") && names.contains("same 12.txt"),
          "Move: 12 files of the same name all kept")
}

/// Cut, Copy and Paste, on a private clipboard so the real one is left alone.
@MainActor
private func clipboardChecks(_ folder: URL) throws {
    let files = FileManager.default
    func make(_ path: String, _ text: String = "x") -> URL {
        let url = folder.appendingPathComponent(path)
        try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
    func folderAt(_ path: String) -> URL {
        let url = folder.appendingPathComponent(path, isDirectory: true)
        try? files.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    func paths(_ urls: [URL]) -> [String] { urls.map { $0.resolvingSymlinksInPath().path } }

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let history = History(file: nil)

    // Where Paste goes.
    let here = folderAt("here")
    let note = make("here/note.txt"), other = make("there/other.txt")
    check(FileActions.pasteFolder(for: [here])?.path == here.standardizedFileURL.path, "Paste: into a dropped folder")
    check(FileActions.pasteFolder(for: [note])?.path == here.standardizedFileURL.path, "Paste: beside a dropped file")
    check(FileActions.pasteFolder(for: [note, other]) == nil, "Paste: two places means no guessing")
    check(FileActions.pasteFolder(for: [URL(string: "https://example.com")!]) == nil, "Paste: a web address has no folder")

    // Cut, then paste, moves.
    board.clearContents()
    if case .nothing = Clipboard.content(of: board) { check(true, "Paste: nothing to paste") }
    else { check(false, "Paste: nothing to paste") }

    let letter = make("from/letter.txt", "cut me"), box = folderAt("from/box")
    _ = make("from/box/inside.txt")
    Clipboard.cut([letter, box], on: board)
    check(files.fileExists(atPath: letter.path), "Cut: nothing moves until Paste")
    let target = folderAt("target")
    guard case .files(let waiting, let cut) = Clipboard.content(of: board) else {
        check(false, "Cut: files on the clipboard"); return
    }
    check(cut && paths(waiting) == paths([letter, box]), "Cut: both items waiting, marked to move")
    let moved = FileActions.paste(Clipboard.content(of: board), into: target)
    check(!files.fileExists(atPath: letter.path) && !files.fileExists(atPath: box.path)
          && read(target.appendingPathComponent("letter.txt")) == "cut me"
          && files.fileExists(atPath: target.appendingPathComponent("box/inside.txt").path),
          "Cut then Paste: moved, folder contents too")
    let entry = history.record("Move", results: moved, isRename: true)
    check(entry.map { history.undo($0) == nil } == true && read(letter) == "cut me", "Cut then Paste: Undo moves back")

    // Which key press moves cut files in Finder.
    check(Clipboard.isPlainPaste("v", .maskCommand) && Clipboard.isPlainPaste("V", [.maskCommand, .maskNonCoalesced]),
          "⌘V: counts as paste")
    check(!Clipboard.isPlainPaste("v", [.maskCommand, .maskAlternate]) && !Clipboard.isPlainPaste("v", [.maskCommand, .maskShift])
          && !Clipboard.isPlainPaste("v", [.maskCommand, .maskControl]) && !Clipboard.isPlainPaste("v", [])
          && !Clipboard.isPlainPaste("c", .maskCommand) && !Clipboard.isPlainPaste(nil, .maskCommand),
          "⌘V: other keys and shortcuts are left alone")
    check(Clipboard.isPlainCut("x", .maskCommand) && Clipboard.isPlainCut("X", [.maskCommand, .maskNonCoalesced]),
          "⌘X: counts as cut")
    check(!Clipboard.isPlainCut("x", [.maskCommand, .maskAlternate]) && !Clipboard.isPlainCut("x", [.maskCommand, .maskShift])
          && !Clipboard.isPlainCut("x", [.maskCommand, .maskControl]) && !Clipboard.isPlainCut("x", [])
          && !Clipboard.isPlainCut("c", .maskCommand) && !Clipboard.isPlainCut(nil, .maskCommand),
          "⌘X: other keys and shortcuts are left alone")
    check(Clipboard.hasCut(on: board), "Cut: still waiting until something else is copied")
    check(Clipboard.moveTitle(forPaste: "Paste Item") == "Move Item Here"
          && Clipboard.moveTitle(forPaste: "Paste 3 Items") == "Move 3 Items Here", "Right-click: Paste becomes Move")
    check(["Paste", "Paste Item Exactly", "Move Item Here", "Copy Item", "Paste and Match Style", ""]
          .allSatisfy { Clipboard.moveTitle(forPaste: $0) == nil }, "Right-click: other entries are left alone")

    // Copy, then paste, copies and never replaces.
    board.clearContents()
    board.writeObjects([letter as NSURL, box as NSURL])
    check(!Clipboard.hasCut(on: board), "Copy: no cut waiting")
    if case .files(_, let cut) = Clipboard.content(of: board) { check(!cut, "Copying forgets an earlier cut") }
    else { check(false, "Copy: files on the clipboard") }
    let taken = make("target/letter.txt", "already here")
    let copied = FileActions.paste(Clipboard.content(of: board), into: target)
    check(copied.flatMap(\.savedFiles).map(\.lastPathComponent) == ["letter 2.txt", "box"],
          "Copy then Paste: a taken name gets a number")
    check(read(letter) == "cut me" && read(taken) == "already here", "Copy then Paste: nothing lost or replaced")
    let beside = FileActions.copy([letter], to: letter.deletingLastPathComponent())
    check(beside.flatMap(\.savedFiles).map(\.lastPathComponent) == ["letter 2.txt"], "Paste into the same folder duplicates")
    let copies = history.record("Paste", results: copied)!
    check(history.undo(copies) == nil && read(letter) == "cut me"
          && !files.fileExists(atPath: target.appendingPathComponent("letter 2.txt").path),
          "Copy then Paste: Undo removes only the copies")
    let itself = FileActions.copy([box], to: box)
    check(itself.first.map { if case .failed = $0.outcome { return true } else { return false } } == true
          && (try? files.contentsOfDirectory(atPath: box.path))?.count == 1,
          "Paste: a folder can't be copied into itself")

    // Text and pictures become files.
    board.clearContents()
    board.setString("hello from the clipboard", forType: .string)
    let first = FileActions.paste(Clipboard.content(of: board), into: target)
    let again = FileActions.paste(Clipboard.content(of: board), into: target)
    check((first + again).flatMap(\.savedFiles).map(\.lastPathComponent) == ["Pasted text.txt", "Pasted text 2.txt"]
          && read(target.appendingPathComponent("Pasted text.txt")) == "hello from the clipboard",
          "Paste: text saved, the second one numbered")

    let dot = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    board.clearContents()
    board.setData(dot.tiffRepresentation!, forType: .tiff)
    board.setString("https://example.com/cat.png", forType: .string)
    let picture = FileActions.paste(Clipboard.content(of: board), into: target).flatMap(\.savedFiles).first
    check(picture?.lastPathComponent == "Pasted picture.png"
          && picture.flatMap { NSBitmapImageRep(data: (try? Data(contentsOf: $0)) ?? Data()) }?.pixelsWide == 3,
          "Paste: a picture copied from the web is saved as a PNG")
    board.setString("words from a document", forType: .string)
    if case .text = Clipboard.content(of: board) { check(true, "Paste: words win over a picture of them") }
    else { check(false, "Paste: words win over a picture of them") }
}
