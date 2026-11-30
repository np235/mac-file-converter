import AppKit
import SwiftUI

@main
struct ConverterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Converter", id: "main") {
            ContentView()
                .environmentObject(appDelegate.model)
                .frame(minWidth: 560, minHeight: 600)
        }
        .defaultSize(width: 640, height: 700)
        .commands {
            // "New" makes no sense here, so the File menu offers Open instead.
            CommandGroup(replacing: .newItem) {
                Button("Open…") { appDelegate.model.chooseFiles() }
                    .keyboardShortcut("o")
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    /// Files dropped on the Dock icon, or opened with "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        model.open(urls)
        application.activate(ignoringOtherApps: true)
    }

    // Changes when menu bar mode arrives.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
