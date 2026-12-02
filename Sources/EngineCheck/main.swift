import AppKit
import ConverterEngine

// Engine self-test. Run with: swift run EngineCheck
// Options: --keep (keep the files), --only=images,pdf,... and a web address to test a live page.

var failures = 0
var passes = 0

func check(_ condition: Bool, _ label: String) {
    Swift.print("\(condition ? "PASS" : "FAIL")  \(label)")
    if condition { passes += 1 } else { failures += 1 }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let only = arguments.first { $0.hasPrefix("--only=") }.map { Set($0.dropFirst(7).split(separator: ",").map(String.init)) }

@MainActor
func runChecks() async throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EngineCheck-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let keep = arguments.contains("--keep")
    defer { if !keep { try? FileManager.default.removeItem(at: folder) } }

    let groups: [(String, (URL) async throws -> Void)] = [
        ("images", imageChecks), ("web", webChecks), ("pdf", pdfChecks), ("unique", uniqueChecks),
        ("text", textChecks), ("media", mediaChecks), ("extras", extraChecks), ("edge", edgeChecks),
        ("formats", formatChecks), ("routes", routeChecks), ("actions", actionChecks), ("stress", stressChecks),
    ]
    for (name, group) in groups where only?.contains(name) ?? true {
        Swift.print("== \(name)")
        let sub = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        do { try await group(sub) } catch { check(false, "\(name): unexpected error \(error)") }
    }

    if let address = arguments.first(where: { !$0.hasPrefix("--") }) {
        let url = try Engine.webAddress(from: address)
        let batch = try Engine.batch(for: [url])
        let results = await Engine.run(Engine.goals(for: batch)[0], on: batch,
                                       options: RunOptions(webOutputFolder: folder))
        check(saved(results) != nil, "live page")
    }
    if keep { Swift.print("Files kept in \(folder.path)") }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    do { try await runChecks() }
    catch { check(false, "unexpected error: \(error)") }
    Swift.print(failures == 0 ? "\nAll \(passes) checks passed." : "\n\(failures) check(s) failed, \(passes) passed.")
    exit(failures == 0 ? 0 : 1)
}
app.run()
