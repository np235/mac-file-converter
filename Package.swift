// swift-tools-version: 5.9
import PackageDescription

// The engine and its self-test. The app itself is built by Converter.xcodeproj.
let package = Package(
    name: "ConverterKit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ConverterEngine", targets: ["ConverterEngine"]),
    ],
    targets: [
        // All the real work. No UI code, so the window and the wheel can both use it.
        .target(name: "ConverterEngine"),
        // Self-test for the engine: swift run EngineCheck
        .executableTarget(name: "EngineCheck", dependencies: ["ConverterEngine"]),
    ]
)
