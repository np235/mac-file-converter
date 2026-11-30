import ImageIO
import SwiftUI

/// Small previews so it's obvious the right photos were picked.
struct ThumbnailStrip: View {
    let urls: [URL]

    private let limit = 5

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(urls.prefix(limit).enumerated()), id: \.offset) { _, url in
                Thumbnail(url: url)
            }
            if urls.count > limit {
                Text("+\(urls.count - limit) more")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: urls.count == 1 ? 150 : 80)
    }
}

private struct Thumbnail: View {
    let url: URL

    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.12))
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .accessibilityLabel(url.lastPathComponent)
        .task(id: url) {
            // Reading the file happens off the main thread.
            image = await Task.detached { Self.load(url) }.value
        }
    }

    private nonisolated static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 400,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
