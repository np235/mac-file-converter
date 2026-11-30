import ConverterEngine
import PDFKit

@MainActor
func extraChecks(_ folder: URL) async throws {
    let photo = folder.appendingPathComponent("big.png")
    makeImage(photo, type: .png, width: 3000, height: 2000)

    // Recipes chain steps and keep only the end result.
    let recipe = Recipe(name: "Turn and email", kind: .image, steps: ["rotate-right", "email"])
    let batch = try Engine.batch(for: [photo])
    let results = await Engine.run(recipe, on: batch)
    if let out = saved(results) {
        check(out.lastPathComponent == "big (Turn and email).jpg", "recipe name: \(out.lastPathComponent)")
        check(info(out)?.height == 2048, "recipe ran both steps")
    } else { check(false, "recipe") }
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    check(files.count == 2, "recipe leaves no in-between files: \(files)")

    let chain = Recipe(name: "Pack", kind: .image, steps: ["pdf", "pdf-safe"])
    check(saved(await Engine.run(chain, on: batch))?.pathExtension == "pdf", "recipe can change file kind")
    let wrong = Recipe(name: "Bad", kind: .image, steps: ["gif"])
    if case .failed = await Engine.run(wrong, on: batch).first?.outcome { check(true, "unusable step explained") }
    else { check(false, "unusable step") }
    check(Engine.recipeSteps(for: .image).contains { $0.id == "one-pdf" }
          && Engine.recipeSteps(for: .pdf).allSatisfy { $0.interaction == .none }, "recipe step list")

    // History undo.
    let store = folder.appendingPathComponent("history.json")
    let history = History(file: store)
    let made = try await run("jpeg", [photo])
    history.record("Works everywhere", results: made)
    check(History(file: store).entries.count == 1, "history is remembered")
    history.undo(history.entries[0])
    check(!FileManager.default.fileExists(atPath: made[0].savedFiles[0].path)
          && FileManager.default.fileExists(atPath: photo.path), "undo removes only the new file")
    let renamed = Renamer.apply([NameSuggestion(url: photo, name: "Holiday")])
    history.record("Rename", results: renamed, isRename: true)
    history.undo(history.entries[0])
    check(FileManager.default.fileExists(atPath: photo.path), "undo puts the old name back")

    // Watched folder.
    let inbox = folder.appendingPathComponent("inbox")
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    makeImage(inbox.appendingPathComponent("old.png"), type: .png, width: 100, height: 100)
    let rule = WatchRule(folder: inbox, kind: .image, action: "jpeg")
    let watcher = FolderWatcher()
    var events = await watcher.check([rule], recipes: [])
    check(events.isEmpty, "watcher ignores files already there")
    makeImage(inbox.appendingPathComponent("new.png"), type: .png, width: 100, height: 100)
    events = await watcher.check([rule], recipes: [])
    check(events.isEmpty, "watcher waits for copying to finish")
    events = await watcher.check([rule], recipes: [])
    check(events.first?.1.first?.savedFiles.first?.path.hasSuffix("inbox/Converted/new.jpg") == true,
          "watcher converts the new file")
    events = await watcher.check([rule], recipes: [])
    check(events.isEmpty, "watcher doesn't repeat itself")

    // Size predictions are close to the truth.
    for id in ["email", "small", "jpeg"] {
        let goal = Engine.goal(id: id, for: batch)!
        let guess = await Engine.estimatedSize(goal, on: batch)
        let real = saved(await Engine.run(goal, on: batch)).map { OutputFile.size(of: $0) }
        check(guess != nil && real != nil && abs(guess! - real!) < real! / 10,
              "\(id) estimate \(guess ?? -1) vs \(real ?? -1)")
    }
}
