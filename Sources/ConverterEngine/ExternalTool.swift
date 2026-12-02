import Foundation

/// Free command line tools used for formats Apple's frameworks don't cover.
public enum ExternalTool: String, CaseIterable, Sendable {
    case ffmpeg, pandoc, cwebp, gif2webp

    /// Looks inside the app first (for a bundled copy), then where Homebrew installs.
    public var url: URL? {
        var folders = ["/opt/homebrew/bin", "/usr/local/bin"]
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("bin").path {
            folders.insert(bundled, at: 0)
        }
        return folders.map { URL(fileURLWithPath: $0).appendingPathComponent(rawValue) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public var isInstalled: Bool { url != nil }

    /// Runs the tool and waits. Cancelling the task stops the tool.
    /// - Parameter inputName: used in the error message if it fails.
    func run(_ arguments: [String], inputName: String, in directory: URL? = nil) async throws {
        guard let url else { throw ConversionError.needsTool(rawValue) }
        let process = Process()
        process.executableURL = url
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { finished in
                    if finished.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: ConversionError.toolFailed(inputName))
                    }
                }
                do {
                    try process.run()
                    if Task.isCancelled { process.terminate() }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: ConversionError.toolFailed(inputName))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
    }
}
