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

    // Each job is listed once, and nothing is offered under two names.
    for kind in FileKind.allCases {
        for count in [1, 2] {
            let urls = (0..<count).map { folder.appendingPathComponent("s\($0).\(kind == .pdf ? "pdf" : "x")") }
            let sample = Batch(kind: kind, urls: urls)
            let groups = Engine.toolGroups(for: sample)
            let shown = Engine.formatChoices(for: sample) + groups.flatMap(\.tools)
            check(Set(shown.map(\.title)).count == shown.count
                  && Set(groups.map(\.title)).count == groups.count,
                  "\(kind) x\(count): no repeated names (\(groups.map(\.title).joined(separator: ", ")))")
            let repeats = shown.enumerated().filter { index, goal in
                shown[..<index].contains {
                    $0.operation == goal.operation && $0.interaction == goal.interaction
                }
            }.map { $0.element.title }
            check(repeats.isEmpty, "\(kind) x\(count): no two buttons do the same thing \(repeats)")
        }
    }
    check(Engine.stepTitle("email", kind: .image) == "Make it smaller: Email size"
          && Engine.stepTitle("social", kind: .image) == "For social media",
          "step names, including ones saved earlier")
    check(Engine.recipeSteps(for: .image).contains { $0.id == "to-png" }, "converting is a recipe step")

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

    // Keep or delete the original.
    let keeper = folder.appendingPathComponent("keeper.png")
    makeImage(keeper, type: .png, width: 200, height: 150)
    let converted = try await run("jpeg", [keeper])
    check(FileManager.default.fileExists(atPath: keeper.path), "converting leaves the original")
    check(Engine.originals(replacedBy: converted) == [keeper], "the original is offered for deleting")
    let log = History(file: nil)
    let made1 = log.record("JPEG", results: converted)!
    check(log.bin([keeper], for: made1) == nil
          && !FileManager.default.fileExists(atPath: keeper.path), "delete moves the original away")
    check(log.entries[0].binned?.count == 1
          && FileManager.default.fileExists(atPath: log.entries[0].binned![0].to.path), "it is in the Trash")
    check(Engine.originals(replacedBy: converted).isEmpty, "nothing left to ask about")
    // The caller's older copy of the entry still brings the original back.
    check(log.undo(made1) == nil && FileManager.default.fileExists(atPath: keeper.path)
          && !FileManager.default.fileExists(atPath: converted[0].savedFiles[0].path),
          "undo restores the original and removes the new file")
    // If the Trash was emptied, the new file is the only copy and must stay.
    let again = try await run("jpeg", [keeper])
    let made2 = log.record("JPEG", results: again)!
    log.bin([keeper], for: made2)
    try FileManager.default.removeItem(at: log.entries[0].binned![0].to)
    check(log.undo(made2) != nil && FileManager.default.fileExists(atPath: again[0].savedFiles[0].path),
          "undo keeps the new file when the original is gone")
    check(Engine.originals(replacedBy: [FileResult(input: photo, outcome: .failed("x")),
                                        FileResult(input: photo, outcome: .skipped("y"))]).isEmpty,
          "nothing offered after a failure or skip")
    let second = folder.appendingPathComponent("second.png")
    makeImage(second, type: .png, width: 200, height: 150)
    let pair = try Engine.batch(for: [photo, second])
    let joined = await Engine.run(Engine.goal(id: "one-pdf", for: pair)!, on: pair)
    check(Engine.originals(replacedBy: joined, batch: pair, combined: true) == [photo, second],
          "joining offers every original")
    check(Engine.combinesFiles(Recipe(name: "j", kind: .image, steps: ["one-pdf"]))
          && !Engine.combinesFiles(chain), "recipes that join are recognised")

    // A watched folder can use the newer "convert to" steps.
    let drop = folder.appendingPathComponent("drop")
    try FileManager.default.createDirectory(at: drop, withIntermediateDirectories: true)
    let toPNG = WatchRule(folder: drop, kind: .image, action: "to-heic")
    let second_watcher = FolderWatcher()
    _ = await second_watcher.check([toPNG], recipes: [])
    makeImage(drop.appendingPathComponent("in.png"), type: .png, width: 100, height: 100)
    _ = await second_watcher.check([toPNG], recipes: [])
    let heic = await second_watcher.check([toPNG], recipes: [])
    check(heic.first?.1.first?.savedFiles.first?.lastPathComponent == "in.heic", "watcher runs a convert step")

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
