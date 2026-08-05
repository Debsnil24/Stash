import AppKit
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

    /// The full-size image, for the preview pane only. Not cached: one at a time,
    /// and holding 500 MB of decoded bitmaps would be worse than re-reading.
    func fullImage(forFilename filename: String, in store: ImageStore) -> NSImage? {
        store.data(forFilename: filename).flatMap(NSImage.init(data:))
    }

    func invalidate(filename: String) {
        thumbnails[filename] = nil
        dimensions[filename] = nil
    }

    private func load(filename: String, in store: ImageStore) -> (thumbnail: NSImage?, size: NSSize?) {
        guard let data = store.data(forFilename: filename),
              let source = NSBitmapImageRep(data: data)
        else { return (nil, nil) }

        let pixelSize = NSSize(width: source.pixelsWide, height: source.pixelsHigh)
        let scale = min(maxEdge / max(pixelSize.width, 1), maxEdge / max(pixelSize.height, 1), 1)
        let target = NSSize(width: max(pixelSize.width * scale, 1), height: max(pixelSize.height * scale, 1))

        let thumbnail = NSImage(size: target)
        thumbnail.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(in: NSRect(origin: .zero, size: target))
        thumbnail.unlockFocus()

        return (thumbnail, pixelSize)
    }
}
