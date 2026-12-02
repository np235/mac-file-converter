import ConverterEngine
import Foundation

/// The file actions wheel's engine parts: path text, Terminal folder, Move and its Undo.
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
