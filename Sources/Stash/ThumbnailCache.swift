import AppKit
import ImageIO
import StashCore

/// Row thumbnails, decoded once.
///
/// `ItemRow` previously read the full PNG off disk and decoded it inside `body`,
/// for a 36 pt icon, on every render pass. This decodes once per filename and
/// hands back an already-downscaled image.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private var thumbnails: [String: NSImage?] = [:]
    /// Pixel dimensions of the original, for the "1024 × 768" line on a row.
    private var dimensions: [String: NSSize?] = [:]

    private let maxEdge: CGFloat = 96

    func thumbnail(forFilename filename: String, in store: ImageStore) -> NSImage? {
        if let cached = thumbnails[filename] { return cached }
        let made = load(filename: filename, in: store)
        thumbnails[filename] = made.thumbnail
        dimensions[filename] = made.size
        return made.thumbnail
    }

    func pixelSize(forFilename filename: String, in store: ImageStore) -> NSSize? {
        if let cached = dimensions[filename] { return cached }
        _ = thumbnail(forFilename: filename, in: store)
        return dimensions[filename] ?? nil
    }

    /// The full-size image, for the preview pane only. Only the last one is kept:
    /// the pane shows one at a time, so this saves re-reading it on every render
    /// without holding 500 MB of decoded bitmaps.
    private var lastFullImage: (filename: String, image: NSImage?)?

    func fullImage(forFilename filename: String, in store: ImageStore) -> NSImage? {
        if let lastFullImage, lastFullImage.filename == filename { return lastFullImage.image }
        let image = store.data(forFilename: filename).flatMap(NSImage.init(data:))
        lastFullImage = (filename, image)
        return image
    }

    func invalidate(filename: String) {
        thumbnails[filename] = nil
        dimensions[filename] = nil
        if lastFullImage?.filename == filename { lastFullImage = nil }
    }

    /// ImageIO decodes straight to the thumbnail size, so a large image is never
    /// fully decoded just to draw a 34 pt badge.
    private func load(filename: String, in store: ImageStore) -> (thumbnail: NSImage?, size: NSSize?) {
        guard let data = store.data(forFilename: filename),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return (nil, nil) }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
        ]
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            .map { NSImage(cgImage: $0, size: .zero) }

        return (thumbnail, NSSize(width: width, height: height))
    }
}
