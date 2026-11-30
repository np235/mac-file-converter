import ConverterEngine
import SwiftUI

/// Advanced choices for people who know which format they want.
struct ImageOptionsView: View {
    @EnvironmentObject private var model: AppModel
    let batch: Batch

    @State private var format = OutputFormat.jpeg
    @State private var quality = 0.85
    @State private var maxSize = 0   // 0 keeps the original size
    @State private var removeDetails = false
    @State private var showPreview = false

    private var goal: Goal {
        let resized = maxSize != 0 || removeDetails
        return Goal(id: "custom", action: .convert, title: "Custom", symbol: "slider.horizontal.3",
                    operation: .image(ConversionSettings(
                        format: format, quality: quality,
                        maxPixelSize: maxSize == 0 ? nil : maxSize, removeDetails: removeDetails)),
                    // A changed copy in the same format still needs doing.
                    nameSuffix: resized ? "changed" : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Choose it yourself")
            Picker("Format", selection: $format) {
                ForEach(OutputFormat.available) { Text($0.displayName).tag($0) }
            }
            Picker("Longest side", selection: $maxSize) {
                Text("Keep original").tag(0)
                ForEach([3840, 2048, 1280, 640], id: \.self) { Text("\($0) pixels").tag($0) }
            }
            if format.isLossy {
                HStack {
                    Slider(value: $quality, in: 0.1...1) { Text("Quality") }
                    Text("\(Int((quality * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(width: 52, alignment: .trailing)
                }
            }
            Toggle("Remove location and camera details", isOn: $removeDetails)
            HStack {
                Button("Convert") { model.run(goal, on: batch) }
                    .buttonStyle(.borderedProminent)
                if format != .pdf {
                    Button("Compare before and after") { showPreview = true }
                }
            }
            .controlSize(.large)
        }
        .frame(maxWidth: 400)
        .sheet(isPresented: $showPreview) {
            CompareView(url: batch.urls[0], goal: goal)
        }
    }
}

/// The original and the result side by side, with their sizes.
struct CompareView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let goal: Goal

    @State private var before: NSImage?
    @State private var after: NSImage?
    @State private var afterSize: Int?
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                side("Before", before, OutputFile.size(of: url))
                side("After", after, afterSize)
            }
            if let problem { Text(problem).foregroundStyle(.secondary) }
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)
        }
        .padding(20)
        .frame(width: 720, height: 460)
        .task { await load() }
    }

    private func side(_ title: String, _ image: NSImage?, _ size: Int?) -> some View {
        VStack(spacing: 8) {
            Text(title).appFont(.heading)
            ZStack {
                Color.secondary.opacity(0.1)
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                } else if problem == nil {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let size {
                let pixels = image?.representations.first.map { "\($0.pixelsWide) × \($0.pixelsHigh), " } ?? ""
                Text(pixels + formatBytes(size)).foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        before = NSImage(contentsOf: url)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ConverterPreview-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let results = await Engine.run(goal, on: Batch(kind: .image, urls: [url]),
                                       options: RunOptions(outputFolder: folder))
        if let made = results.first?.savedFiles.first, let data = try? Data(contentsOf: made) {
            after = NSImage(data: data)
            afterSize = data.count
        } else if case .skipped(let reason) = results.first?.outcome {
            problem = reason
        } else if case .failed(let reason) = results.first?.outcome {
            problem = reason
        }
    }
}
