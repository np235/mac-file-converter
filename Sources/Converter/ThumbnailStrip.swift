import QuickLookThumbnailing
import SwiftUI

/// Small previews so it's obvious the right files were picked.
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
                    .appFont(.large)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: urls.count == 1 ? 140 : 80)
    }
}

private struct Thumbnail: View {
    let url: URL

    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.35)))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.12))
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(url.lastPathComponent)
        .help(url.lastPathComponent)
        .task(id: url) {
            // Works for photos, PDFs, videos and documents alike.
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: 240, height: 160), scale: 2,
                representationTypes: .all)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
    }
}
