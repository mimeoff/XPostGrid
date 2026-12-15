import AppKit
import ImageIO
import SwiftUI

/// Loads an image only when its card is on screen (the columns are lazy), decodes it off the main thread at the
/// size it is shown, and keeps it in memory so scrolling back does not fetch or decode it again.
struct CachedImage<Content: View, Placeholder: View>: View {
    let url: URL?
    let content: (Image) -> Content
    let placeholder: () -> Placeholder
    @State private var image: NSImage?
    /// Off where a view is only measured, never seen (the workbench's measuring): nothing is fetched there.
    @Environment(\.loadsImages) private var loads

    init(url: URL?, @ViewBuilder content: @escaping (Image) -> Content,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.content = content
        self.placeholder = placeholder
        _image = State(initialValue: url.flatMap { ImagePipeline.shared.cached($0) })
    }

    var body: some View {
        Group {
            if let image {
                content(Image(nsImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let cached = ImagePipeline.shared.cached(url) { image = cached; return }
            guard loads else { return }
            // A failed fetch (the network faltering, too many at once) is tried again while the picture is in
            // view, a little later each time, rather than leaving the placeholder for good.
            for delay in [0, 2, 5, 10, 20, 40] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled else { return }
                if let loaded = await ImagePipeline.shared.image(for: url) {
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.15)) { image = loaded }
                    return
                }
            }
        }
    }
}

@MainActor
final class ImagePipeline {
    static let shared = ImagePipeline()
    /// Wide enough for a 560pt column on a Retina screen.
    nonisolated private static let maxPixel: CGFloat = 1200
    private let cache = NSCache<NSURL, NSImage>()
    private var loading: [URL: Task<NSImage?, Never>] = [:]

    private init() {
        // Decoded pictures for about the screens around the one in view; ones scrolled far away are loaded again
        // (from the URL cache) when they come back.
        cache.totalCostLimit = 128 * 1024 * 1024
    }

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func image(for url: URL) async -> NSImage? {
        if let image = cached(url) { return image }
        // Two cards showing the same picture (an avatar) share one download.
        let task = loading[url] ?? Task.detached(priority: .userInitiated) {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return Self.decode(data)
        }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image {
            let pixels = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
            cache.setObject(image, forKey: url as NSURL, cost: pixels * 4)
        }
        return image
    }

    nonisolated private static func decode(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

extension EnvironmentValues {
    /// Whether CachedImage fetches its picture (off for views only measured).
    @Entry var loadsImages = true
}
